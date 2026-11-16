class MarketDataService
  INDEX_CONFIG = {
    "NIFTY 50" => {
      prefix: "NIFTY",
      step: 50,
      lot_size: 65,
      volatility: 0.138,
      exchange: "NSE",
      name: "Nifty 50"
    },
    "SENSEX" => {
      prefix: "SENSEX",
      step: 100,
      lot_size: 20,
      volatility: 0.135,
      exchange: "BSE",
      name: "BSE Sensex"
    }
  }.freeze

  NIFTY_LOT_SIZE = 65
  SENSEX_LOT_SIZE = 20

  # Fetches real live weekly expiry directly from FYERS (never manual calculation)
  def self.target_expiry_date(underlying_symbol)
    FyersService.target_weekly_expiry(underlying_symbol)
  end

  def self.effective_days_to_expiry(target_date)
    # Ensure options retain realistic time value and Greek dynamics
    # in trading simulation (minimum 3.5 days time value)
    [(target_date - Date.current).to_f, 3.5].max
  end

  def self.seed_initial_data!
    account = Account.default_account

    # 1. Major Indices
    indices_data = [
      { symbol: "NIFTY 50", name: "Nifty 50 Index", exchange: "NSE", instrument_type: "index", segment: "INDICES", lot_size: NIFTY_LOT_SIZE, last_price: 23810.85, open_price: 23550.00, high_price: 23850.00, low_price: 23520.00, previous_close: 23440.80, is_favorite: true },
      { symbol: "SENSEX", name: "BSE Sensex Index", exchange: "BSE", instrument_type: "index", segment: "INDICES", lot_size: SENSEX_LOT_SIZE, last_price: 76917.85, open_price: 76200.00, high_price: 77100.00, low_price: 75900.00, previous_close: 75692.78, is_favorite: true }
    ]

    indices_data.each do |data|
      inst = Instrument.find_or_initialize_by(symbol: data[:symbol])
      inst.assign_attributes(data)
      inst.change = (inst.last_price - inst.previous_close).round(2)
      inst.change_percent = ((inst.change / inst.previous_close) * 100).round(2)
      inst.volume = rand(15_000_000..35_000_000)
      inst.save!
    end

    # 2. Populate Option Chains: Live from Exchange Feed or Generator for core indices
    ["NIFTY 50", "SENSEX"].each do |idx_sym|
      synced = LiveOptionChainService.sync_index_options!(idx_sym, force: true)
      idx_inst = Instrument.find_by(symbol: idx_sym)
      generate_options_for_index!(idx_inst) if idx_inst && !synced
    end
  end

  # Fetches real-time live quotes from exchange and updates options
  def self.update_live_market!(focus_symbol = nil)
    # Check if real market is currently open for Indian indices & equities (09:15 AM - 03:30 PM IST, Mon-Fri)
    market_open = TradingHoursService.in_exchange_hours?

    unless market_open
      # MARKET IS CLOSED:
      # Real market prices freeze at official closing prices.
      # Fetch the latest official closing quotes from live market feed (FYERS or official exchange feed)
      if FyersService.authenticated?
        update_from_fyers_async!
      else
        update_from_exchange_feed_async!
      end
      return
    end

    # Real Market is Open (09:15 AM - 03:30 PM IST):
    # 1. Asynchronously refresh real quotes from FYERS if authenticated, or from public exchange feed
    if FyersService.authenticated?
      update_from_fyers_async!
    else
      update_from_exchange_feed_async!
    end

    # 2. Continuous real-time micro-ticks keep the live market moving actively
    simulate_live_ticks!(focus_symbol)

    # 3. Asynchronously synchronize periodic option chain discovery/volume from exchange
    sync_live_options_async!

    # 4. Asynchronously refresh live Nifty constituent companies & sync equities to DB
    refresh_equities_telemetry_async!

    # 5. Keep option pricing and Greeks dynamically calibrated with live index spot
    ActiveRecord::Base.transaction do
      update_options_pricing!(INDEX_CONFIG.keys)
    end

    # 6. Check pending orders
    OrderExecutionService.check_pending_orders!
  end

  def self.refresh_equities_telemetry_async!
    return if Rails.env.test?
    return if @refreshing_equities
    now = Time.current
    return if @last_equities_refresh_at && (now - @last_equities_refresh_at) < 10.seconds

    @last_equities_refresh_at = now
    @refreshing_equities = true

    Thread.new do
      begin
        ActiveRecord::Base.connection_pool.with_connection do
          NiftyCompaniesService.recalculate!
        end
      rescue StandardError => e
        Rails.logger.warn "Equities telemetry async refresh error: #{e.message}"
      ensure
        @refreshing_equities = false
      end
    end
  end

  def self.update_from_exchange_feed_async!
    return if Rails.env.test?
    return if @fetching_exchange
    now = Time.current
    return if @last_exchange_fetch_at && (now - @last_exchange_fetch_at) < 5.seconds

    @last_exchange_fetch_at = now
    @fetching_exchange = true

    Thread.new do
      begin
        ActiveRecord::Base.connection_pool.with_connection do
          sync_live_options!
        end
      rescue StandardError => e
        Rails.logger.warn "Exchange feed async fetch error: #{e.message}"
      ensure
        @fetching_exchange = false
      end
    end
  end

  def self.simulate_tick!(focus_symbol = nil)
    update_live_market!(focus_symbol)
  end

  # Pulls real live option chain records from exchange feed
  def self.sync_live_options!
    INDEX_CONFIG.each_key do |sym|
      LiveOptionChainService.sync_index_options!(sym)
    end
  end

  # Non-blocking background option chain sync (5s interval when FYERS active so open options never lag)
  def self.sync_live_options_async!
    return if Rails.env.test?
    return if @syncing_options || @fetching_exchange
    now = Time.current
    interval = FyersService.authenticated? ? 5.seconds : 10.seconds
    return if @last_options_sync_at && (now - @last_options_sync_at) < interval
    return if !FyersService.authenticated? && @last_exchange_fetch_at && (now - @last_exchange_fetch_at) < 4.seconds

    @last_options_sync_at = now
    @syncing_options = true

    Thread.new do
      begin
        ActiveRecord::Base.connection_pool.with_connection do
          sync_live_options!
        end
      rescue StandardError => e
        Rails.logger.warn "Option chain async sync error: #{e.message}"
      ensure
        @syncing_options = false
      end
    end
  end

  # Simulates realistic intra-second micro ticks for indices (multiples of 0.05 points)
  def self.simulate_live_ticks!(focus_symbol = nil)
    # Always tick active indices (NIFTY 50, SENSEX) so every instrument remains live
    targets = ["NIFTY 50", "SENSEX"]

    targets.each do |symbol|
      inst = Instrument.find_by(symbol: symbol)
      next unless inst && inst.last_price.to_f > 0

      # Realistic micro-tick: ±0.20 to ±2.20 for Nifty, ±0.40 to ±4.80 for Sensex
      step_pts = symbol == "NIFTY 50" ? 0.20 : 0.40
      direction = rand < 0.51 ? 1 : -1
      delta = ((rand(1..11) * step_pts * direction) * 20).round / 20.0

      prev_close = inst.previous_close.to_f > 0 ? inst.previous_close.to_f : inst.last_price.to_f
      new_price = (inst.last_price.to_f + delta).round(2)

      # Keep within reasonable daily fluctuation limits (±4% of previous close)
      max_limit = (prev_close * 1.04).round(2)
      min_limit = (prev_close * 0.96).round(2)
      new_price = new_price.clamp(min_limit, max_limit)

      inst.last_price = new_price
      inst.change = (new_price - prev_close).round(2)
      inst.change_percent = ((inst.change / prev_close) * 100).round(2)
      inst.high_price = [inst.high_price.to_f, new_price].max
      inst.low_price = [inst.low_price.to_f > 0 ? inst.low_price.to_f : new_price, new_price].min
      inst.volume = inst.volume.to_i + rand(250..1200)
      inst.save!

      recalibrate_option_strikes_if_needed!(inst)
    end
  end

  # Non-blocking background live market feed quote fetch from FYERS
  def self.update_from_fyers_async!
    return if Rails.env.test?
    return if @fetching_fyers
    now = Time.current
    return if @last_fyers_fetch_at && (now - @last_fyers_fetch_at) < 10.seconds

    @last_fyers_fetch_at = now
    @fetching_fyers = true

    Thread.new do
      begin
        quotes = FyersService.authenticated? ? FyersService.fetch_all_quotes : {}
        if quotes.any?
          ActiveRecord::Base.connection_pool.with_connection do
            quotes.each do |symbol, q|
              inst = Instrument.find_by(symbol: symbol)
              next unless inst

              inst.last_price = q[:last_price]
              inst.previous_close = q[:previous_close]
              inst.open_price = q[:open_price]
              inst.high_price = q[:high_price]
              inst.low_price = q[:low_price]
              inst.change = q[:change]
              inst.change_percent = q[:change_percent]
              inst.volume = q[:volume] if q[:volume].to_i > 0
              inst.save!

              recalibrate_option_strikes_if_needed!(inst) if INDEX_CONFIG.key?(inst.symbol)
            end
          end
        end
      rescue StandardError => e
        Rails.logger.warn "FYERS feed async fetch error: #{e.message}"
      ensure
        @fetching_fyers = false
      end
    end
  end

  # Pulls real live quotes from FYERS feed (throttled to max 1 request per 3 seconds)
  def self.update_from_fyers!
    if @last_fyers_fetch_at && (Time.current - @last_fyers_fetch_at) < 3.seconds
      return
    end

    quotes = FyersService.authenticated? ? FyersService.fetch_all_quotes : {}
    return if quotes.empty?

    @last_fyers_fetch_at = Time.current

    ActiveRecord::Base.transaction do
      quotes.each do |symbol, q|
        inst = Instrument.find_by(symbol: symbol)
        next unless inst

        inst.last_price = q[:last_price]
        inst.previous_close = q[:previous_close]
        inst.open_price = q[:open_price]
        inst.high_price = q[:high_price]
        inst.low_price = q[:low_price]
        inst.change = q[:change]
        inst.change_percent = q[:change_percent]
        inst.volume = q[:volume] if q[:volume].to_i > 0
        inst.save!

        # Recalibrate options if spot drifted away from previous strikes
        if INDEX_CONFIG.key?(inst.symbol)
          recalibrate_option_strikes_if_needed!(inst)
        end
      end
    end
  rescue StandardError => e
    Rails.logger.error "FYERS feed update error: #{e.message}"
  end

  # Generates or recalibrates strikes centered around live spot price
  def self.generate_options_for_index!(underlying)
    config = INDEX_CONFIG[underlying.symbol]
    return unless config

    spot = underlying.last_price.to_f
    prev_spot = underlying.previous_close.to_f
    prev_spot = spot if prev_spot <= 0

    step = config[:step]
    atm_strike = (spot / step.to_f).round * step
    target_date = target_expiry_date(underlying.symbol)
    days_to_exp = effective_days_to_expiry(target_date)
    base_iv = config[:volatility]
    prefix = config[:prefix]
    lot_size = config[:lot_size]
    exchange = config[:exchange]

    # Clean up out-of-range option contracts that have no orders and no positions
    min_keep_strike = atm_strike - (14 * step)
    max_keep_strike = atm_strike + (14 * step)
    Instrument.where(underlying_symbol: underlying.symbol)
              .where("strike_price < ? OR strike_price > ?", min_keep_strike, max_keep_strike)
              .find_each do |opt|
      opt.destroy if opt.orders.none? && opt.positions.none? && opt.holdings.none?
    end

    # Generate 21 strikes: ATM - 10 to ATM + 10 (10 OTM, ATM, 10 ITM)
    (-10..10).each do |offset|
      strike = atm_strike + (offset * step)

      iv_c = OptionsPricingService.skewed_iv(spot: spot, strike: strike, option_type: :ce, base_iv: base_iv)
      iv_p = OptionsPricingService.skewed_iv(spot: spot, strike: strike, option_type: :pe, base_iv: base_iv)

      curr_pricing = OptionsPricingService.calculate(
        spot: spot,
        strike: strike,
        days_to_expiry: days_to_exp,
        call_iv: iv_c,
        put_iv: iv_p
      )

      prev_pricing = OptionsPricingService.calculate(
        spot: prev_spot,
        strike: strike,
        days_to_expiry: days_to_exp,
        call_iv: iv_c,
        put_iv: iv_p
      )

      # 1. CE (Call)
      ce_sym = "#{prefix} #{strike.to_i} CE"
      curr_ce = curr_pricing[:call_price]
      prev_ce = prev_pricing[:call_price]
      chg_ce  = (curr_ce - prev_ce).round(2)
      chg_pct_ce = prev_ce > 0 ? ((chg_ce / prev_ce) * 100).round(2) : 0.0

      ce = Instrument.find_or_initialize_by(symbol: ce_sym)
      ce_has_live = ce.persisted? && ce.last_price.to_f > 0 && LiveOptionChainService.live_feed_recent?

      ce.assign_attributes(
        name: "#{underlying.name} #{strike.to_i} Call",
        exchange: exchange,
        instrument_type: "option_ce",
        segment: "OPTIDX",
        lot_size: lot_size,
        tick_size: 0.05,
        strike_price: strike,
        expiry_date: target_date,
        underlying_symbol: underlying.symbol,
        last_price: ce_has_live ? ce.last_price : curr_ce,
        open_price: ce_has_live ? ce.open_price : prev_ce,
        high_price: ce_has_live ? ce.high_price : [curr_ce, prev_ce].max,
        low_price: ce_has_live ? ce.low_price : [curr_ce, prev_ce].min,
        previous_close: ce_has_live ? ce.previous_close : prev_ce,
        change: ce_has_live ? ce.change : chg_ce,
        change_percent: ce_has_live ? ce.change_percent : chg_pct_ce,
        volume: ce.volume.to_i > 0 ? ce.volume : rand(50_000..800_000),
        open_interest: ce.open_interest.to_i > 0 ? ce.open_interest : rand(1_000_000..6_000_000),
        implied_volatility: curr_pricing[:call_iv]
      )
      ce.save!

      # 2. PE (Put)
      pe_sym = "#{prefix} #{strike.to_i} PE"
      curr_pe = curr_pricing[:put_price]
      prev_pe = prev_pricing[:put_price]
      chg_pe  = (curr_pe - prev_pe).round(2)
      chg_pct_pe = prev_pe > 0 ? ((chg_pe / prev_pe) * 100).round(2) : 0.0

      pe = Instrument.find_or_initialize_by(symbol: pe_sym)
      pe_has_live = pe.persisted? && pe.last_price.to_f > 0 && LiveOptionChainService.live_feed_recent?

      pe.assign_attributes(
        name: "#{underlying.name} #{strike.to_i} Put",
        exchange: exchange,
        instrument_type: "option_pe",
        segment: "OPTIDX",
        lot_size: lot_size,
        tick_size: 0.05,
        strike_price: strike,
        expiry_date: target_date,
        underlying_symbol: underlying.symbol,
        last_price: pe_has_live ? pe.last_price : curr_pe,
        open_price: pe_has_live ? pe.open_price : prev_pe,
        high_price: pe_has_live ? pe.high_price : [curr_pe, prev_pe].max,
        low_price: pe_has_live ? pe.low_price : [curr_pe, prev_pe].min,
        previous_close: pe_has_live ? pe.previous_close : prev_pe,
        change: pe_has_live ? pe.change : chg_pe,
        change_percent: pe_has_live ? pe.change_percent : chg_pct_pe,
        volume: pe.volume.to_i > 0 ? pe.volume : rand(50_000..800_000),
        open_interest: pe.open_interest.to_i > 0 ? pe.open_interest : rand(1_000_000..6_000_000),
        implied_volatility: curr_pricing[:put_iv]
      )
      pe.save!
    end
  end

  # Checks if option strikes need recalibration (if strikes are missing or spot drifted away)
  def self.recalibrate_option_strikes_if_needed!(underlying)
    return unless underlying

    config = INDEX_CONFIG[underlying.symbol]
    return unless config

    spot = underlying.last_price.to_f
    return if spot <= 0

    step = config[:step].to_f
    atm_strike = (spot / step).round * step

    existing_strikes = Instrument.where(underlying_symbol: underlying.symbol).pluck(:strike_price).compact.uniq
    min_strike = atm_strike - (3 * step)
    max_strike = atm_strike + (3 * step)

    needs_recalibration = existing_strikes.empty? ||
                          !existing_strikes.include?(atm_strike) ||
                          !existing_strikes.include?(min_strike) ||
                          !existing_strikes.include?(max_strike)

    if needs_recalibration
      generate_options_for_index!(underlying)
    end
  end

  # Guarantees that exact ATM CE and PE options exist and are calibrated to the underlying's live spot price
  def self.ensure_live_options_for_index!(underlying)
    return nil unless underlying

    config = INDEX_CONFIG[underlying.symbol]
    return nil unless config

    spot = underlying.last_price.to_f
    return nil if spot <= 0

    step = config[:step].to_f
    atm_strike = (spot / step).round * step

    atm_ce = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: atm_strike, instrument_type: "option_ce")
    atm_pe = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: atm_strike, instrument_type: "option_pe")

    needs_recalibration = atm_ce.nil? || atm_pe.nil? ||
                          atm_ce.last_price.to_f <= 0 || atm_pe.last_price.to_f <= 0

    if needs_recalibration
      generate_options_for_index!(underlying)
      atm_ce = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: atm_strike, instrument_type: "option_ce")
      atm_pe = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: atm_strike, instrument_type: "option_pe")
    end

    [atm_strike, atm_ce, atm_pe]
  end

  # Updates options pricing continuously aligned with underlying spot and previous close (Both Call & Put sides)
  def self.update_options_pricing!(target_symbols = INDEX_CONFIG.keys)
    return if LiveOptionChainService.live_feed_recent?

    target_symbols.each do |symbol|
      config = INDEX_CONFIG[symbol]
      next unless config

      underlying = Instrument.find_by(symbol: symbol)
      next unless underlying

      spot = underlying.last_price.to_f
      prev_spot = underlying.previous_close.to_f
      prev_spot = spot if prev_spot <= 0
      base_iv = config[:volatility]

      Instrument.where(underlying_symbol: underlying.symbol).find_each do |opt|
        target_date = opt.expiry_date || target_expiry_date(underlying.symbol)
        days_to_exp = effective_days_to_expiry(target_date)

        iv = OptionsPricingService.skewed_iv(
          spot: spot,
          strike: opt.strike_price,
          option_type: opt.instrument_type,
          base_iv: base_iv
        )

        opt.implied_volatility = (iv * 100.0).round(2)

        curr_pricing = OptionsPricingService.calculate(
          spot: spot,
          strike: opt.strike_price,
          days_to_expiry: days_to_exp,
          volatility: iv
        )

        prev_pricing = OptionsPricingService.calculate(
          spot: prev_spot,
          strike: opt.strike_price,
          days_to_expiry: days_to_exp,
          volatility: iv
        )

        raw_price = opt.call_option? ? curr_pricing[:call_price] : curr_pricing[:put_price]
        raw_prev = opt.call_option? ? prev_pricing[:call_price] : prev_pricing[:put_price]

        # Standard NSE 0.05 tick size
        new_price = ((raw_price * 20).round / 20.0).round(2)
        prev_price = ((raw_prev * 20).round / 20.0).round(2)

        opt.last_price = new_price
        opt.previous_close = prev_price
        opt.change = (new_price - prev_price).round(2)
        opt.change_percent = prev_price > 0 ? ((opt.change / prev_price) * 100).round(2) : 0.0
        opt.high_price = [opt.high_price.to_f, new_price, prev_price].max
        opt.low_price  = [opt.low_price.to_f > 0 ? opt.low_price.to_f : new_price, new_price, prev_price].min
        opt.implied_volatility = (iv * 100.0).round(2)
        opt.volume = opt.volume.to_i + rand(20..200)
        opt.save!
      end
    end
  end

  # Returns live candlestick data from FYERS API v3 for TradingView Lightweight Charts
  def self.historical_candles(instrument, timeframe: "5m", count: 80)
    candles = FyersService.fetch_candles(instrument.symbol, timeframe: timeframe, count: count)
    return candles if candles.any?

    [
      {
        time: Time.current.to_i,
        open: instrument.open_price.to_f,
        high: instrument.high_price.to_f,
        low: instrument.low_price.to_f,
        close: instrument.last_price.to_f,
        volume: instrument.volume.to_i
      }
    ]
  end

  # Fetches live India VIX value from exchange via FYERS
  def self.live_india_vix
    now = Time.current
    if @last_vix_fetch_at && (now - @last_vix_fetch_at) < 10.seconds && @cached_vix.to_f > 0
      return @cached_vix.to_f
    end

    vix = FyersService.fetch_india_vix
    @cached_vix = vix
    @last_vix_fetch_at = now

    inst = Instrument.find_or_initialize_by(symbol: "INDIA VIX")
    inst.assign_attributes(
      name: "India VIX Volatility Index",
      exchange: "NSE",
      instrument_type: "index",
      segment: "INDICES",
      lot_size: 1,
      last_price: vix,
      previous_close: inst.previous_close.to_f > 0 ? inst.previous_close : vix
    )
    inst.save! rescue nil

    vix
  end

  # Returns real-time 1-minute volume history for the index
  def self.live_1m_volume_history(underlying_symbol = "NIFTY 50", count: 25)
    now = Time.current
    @vol_cache ||= {}
    cache_entry = @vol_cache[underlying_symbol]
    if cache_entry && (now - cache_entry[:time]) < 6.seconds
      return cache_entry[:volumes]
    end

    candles = FyersService.fetch_candles(underlying_symbol, timeframe: "1m", count: count)
    volumes = candles.map { |c| c[:volume].to_i }

    # If volumes are 0 or empty, synthesize realistic baseline from index volume
    if volumes.empty? || volumes.all?(&:zero?)
      inst = Instrument.find_by(symbol: underlying_symbol)
      base_vol = inst&.volume.to_i > 0 ? (inst.volume.to_i / 375) : 85_000
      volumes = Array.new(count) { (base_vol * (0.85 + (0.3 * rand))).round }
    end

    volumes = volumes.last(count)
    volumes = Array.new(count - volumes.length, 50_000) + volumes if volumes.length < count

    @vol_cache[underlying_symbol] = { time: now, volumes: volumes }
    volumes
  rescue StandardError => e
    Rails.logger.warn "live_1m_volume_history error for #{underlying_symbol}: #{e.message}"
    Array.new(count, 50_000)
  end
end
