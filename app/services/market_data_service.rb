class MarketDataService
  INDEX_CONFIG = {
    "NIFTY 50" => {
      prefix: "NIFTY",
      step: 50,
      lot_size: 25,
      volatility: 0.138,
      expiry_wday: 4, # Thursday (NSE)
      exchange: "NSE",
      name: "Nifty 50"
    },
    "BANKNIFTY" => {
      prefix: "BANKNIFTY",
      step: 100,
      lot_size: 15,
      volatility: 0.165,
      expiry_wday: 4, # Thursday (NSE)
      exchange: "NSE",
      name: "Nifty Bank"
    },
    "SENSEX" => {
      prefix: "SENSEX",
      step: 100,
      lot_size: 10,
      volatility: 0.135,
      expiry_wday: 5, # Friday (BSE)
      exchange: "BSE",
      name: "BSE Sensex"
    }
  }.freeze

  NIFTY_LOT_SIZE = 25
  SENSEX_LOT_SIZE = 10
  BANKNIFTY_LOT_SIZE = 15

  def self.target_expiry_date(underlying_symbol)
    config = INDEX_CONFIG[underlying_symbol]
    target_wday = config ? config[:expiry_wday] : 4
    d = Date.current
    expiry = d + ((target_wday - d.wday) % 7).days
    expiry += 7.days if expiry <= d
    expiry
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
      { symbol: "NIFTY 50", name: "Nifty 50 Index", exchange: "NSE", instrument_type: "index", segment: "INDICES", lot_size: NIFTY_LOT_SIZE, last_price: 22811.35, open_price: 23016.00, high_price: 23120.90, low_price: 22649.90, previous_close: 22888.95, is_favorite: true },
      { symbol: "SENSEX", name: "BSE Sensex Index", exchange: "BSE", instrument_type: "index", segment: "INDICES", lot_size: SENSEX_LOT_SIZE, last_price: 73709.69, open_price: 74337.93, high_price: 74682.19, low_price: 73229.45, previous_close: 73852.90, is_favorite: true },
      { symbol: "BANKNIFTY", name: "Nifty Bank Index", exchange: "NSE", instrument_type: "index", segment: "INDICES", lot_size: BANKNIFTY_LOT_SIZE, last_price: 54976.90, open_price: 55200.00, high_price: 55400.00, low_price: 54700.00, previous_close: 55488.10, is_favorite: true }
    ]

    indices_data.each do |data|
      inst = Instrument.find_or_initialize_by(symbol: data[:symbol])
      inst.assign_attributes(data)
      inst.change = (inst.last_price - inst.previous_close).round(2)
      inst.change_percent = ((inst.change / inst.previous_close) * 100).round(2)
      inst.volume = rand(15_000_000..35_000_000)
      inst.save!
    end

    # 2. Key Constituent Equities
    equities_data = [
      { symbol: "RELIANCE", name: "Reliance Industries Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE002A01018", last_price: 2748.50, open_price: 2735.00, high_price: 2762.00, low_price: 2728.00, previous_close: 2738.00 },
      { symbol: "HDFCBANK", name: "HDFC Bank Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE040A01034", last_price: 1684.20, open_price: 1675.00, high_price: 1692.00, low_price: 1670.00, previous_close: 1678.00 },
      { symbol: "ICICIBANK", name: "ICICI Bank Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE090A01021", last_price: 1248.80, open_price: 1240.00, high_price: 1255.00, low_price: 1238.00, previous_close: 1242.00 },
      { symbol: "INFY", name: "Infosys Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE009A01021", last_price: 1892.40, open_price: 1880.00, high_price: 1905.00, low_price: 1876.00, previous_close: 1885.00 },
      { symbol: "TCS", name: "Tata Consultancy Services Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE467B01029", last_price: 4125.00, open_price: 4100.00, high_price: 4145.00, low_price: 4095.00, previous_close: 4110.00 },
      { symbol: "ITC", name: "ITC Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE154A01025", last_price: 496.75, open_price: 494.00, high_price: 499.50, low_price: 493.00, previous_close: 494.50 },
      { symbol: "LT", name: "Larsen & Toubro Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE018A01030", last_price: 3624.00, open_price: 3600.00, high_price: 3645.00, low_price: 3590.00, previous_close: 3605.00 },
      { symbol: "SBIN", name: "State Bank of India", exchange: "NSE", instrument_key: "NSE_EQ|INE062A01020", last_price: 816.30, open_price: 812.00, high_price: 822.00, low_price: 810.00, previous_close: 813.00 },
      { symbol: "BHARTIARTL", name: "Bharti Airtel Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE397D01024", last_price: 1678.00, open_price: 1665.00, high_price: 1686.00, low_price: 1660.00, previous_close: 1670.00 },
      { symbol: "TATAMOTORS", name: "Tata Motors Ltd", exchange: "NSE", instrument_key: "NSE_EQ|INE155A01022", last_price: 948.50, open_price: 940.00, high_price: 954.00, low_price: 938.00, previous_close: 942.00 }
    ]

    equities_data.each do |data|
      inst = Instrument.find_or_initialize_by(symbol: data[:symbol])
      inst.assign_attributes(
        data.merge(
          instrument_type: "equity",
          segment: "EQ",
          lot_size: 1,
          tick_size: 0.05,
          is_favorite: %w[RELIANCE HDFCBANK INFY].include?(data[:symbol])
        )
      )
      inst.change = (inst.last_price - inst.previous_close).round(2)
      inst.change_percent = ((inst.change / inst.previous_close) * 100).round(2)
      inst.volume = rand(1_500_000..8_000_000)
      inst.save!
    end

    # 3. Populate Option Chains: Live from Exchange Feed for NIFTY, BANKNIFTY, and SENSEX
    nifty_synced  = LiveOptionChainService.sync_index_options!("NIFTY 50", force: true)
    bn_synced     = LiveOptionChainService.sync_index_options!("BANKNIFTY", force: true)
    sensex_synced = LiveOptionChainService.sync_index_options!("SENSEX", force: true)

    idx_nifty = Instrument.find_by(symbol: "NIFTY 50")
    generate_options_for_index!(idx_nifty) if idx_nifty && !nifty_synced

    idx_bn = Instrument.find_by(symbol: "BANKNIFTY")
    generate_options_for_index!(idx_bn) if idx_bn && !bn_synced

    idx_sx = Instrument.find_by(symbol: "SENSEX")
    generate_options_for_index!(idx_sx) if idx_sx && !sensex_synced

    # 4. Populate Live MCX Commodities (Gold, Gold Mini, Silver, Crude Oil)
    LiveMcxService.sync_live_mcx!(force: true)

    # 5. Populate sample demo position & holding if user has none
    if account.positions.empty?
      nifty_opt = Instrument.where(underlying_symbol: "NIFTY 50", instrument_type: "option_ce").first
      if nifty_opt
        OrderExecutionService.execute_order!(
          account: account,
          instrument: nifty_opt,
          order_type: "MARKET",
          transaction_type: "BUY",
          product_type: "MIS",
          quantity: nifty_opt.lot_size,
          price: nifty_opt.last_price
        )
      end

      sample_eq = Instrument.find_by(symbol: "RELIANCE")
      if sample_eq
        OrderExecutionService.execute_order!(
          account: account,
          instrument: sample_eq,
          order_type: "MARKET",
          transaction_type: "BUY",
          product_type: "CNC",
          quantity: 25,
          price: sample_eq.last_price
        )
      end
    end
  end

  # Fetches real-time live quotes from exchange and updates options
  def self.update_live_market!
    update_from_yahoo!
    sync_live_options!
    LiveMcxService.sync_live_mcx!
    OrderExecutionService.check_pending_orders!
  end

  def self.simulate_tick!
    update_live_market!
  end

  # Pulls real live option chain records from exchange feed
  def self.sync_live_options!
    # 1. Sync real live option chains from exchange feed for all 3 indices
    nifty_synced  = LiveOptionChainService.sync_index_options!("NIFTY 50")
    bn_synced     = LiveOptionChainService.sync_index_options!("BANKNIFTY")
    sensex_synced = LiveOptionChainService.sync_index_options!("SENSEX")

    # 2. If live feed fails for any index, run mathematical pricing engine as fallback
    fallback_indices = []
    fallback_indices << "NIFTY 50" unless nifty_synced
    fallback_indices << "BANKNIFTY" unless bn_synced
    fallback_indices << "SENSEX" unless sensex_synced

    update_options_pricing!(fallback_indices) if fallback_indices.any?
  end

  # Pulls real live quotes from Yahoo Finance (throttled to max 1 request per 5 seconds)
  def self.update_from_yahoo!
    if @last_yahoo_fetch_at && (Time.current - @last_yahoo_fetch_at) < 5.seconds
      return
    end

    quotes = YahooFinanceService.fetch_all_quotes
    return if quotes.empty?

    @last_yahoo_fetch_at = Time.current

    ActiveRecord::Base.transaction do
      quotes.each do |symbol, q|
        inst = Instrument.find_by(symbol: symbol)
        next unless inst

        # For NIFTY 50, BANKNIFTY, and SENSEX, LiveOptionChainService provides authoritative live spot from exchange
        if symbol.in?(["NIFTY 50", "BANKNIFTY", "SENSEX"]) && inst.last_price.to_f > 0
          next
        end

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
    Rails.logger.error "Yahoo Finance update error: #{e.message}"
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
    min_keep_strike = atm_strike - (8 * step)
    max_keep_strike = atm_strike + (8 * step)
    Instrument.where(underlying_symbol: underlying.symbol)
              .where("strike_price < ? OR strike_price > ?", min_keep_strike, max_keep_strike)
              .find_each do |opt|
      opt.destroy if opt.orders.none? && opt.positions.none? && opt.holdings.none?
    end

    # Generate 13 strikes: ATM - 6 to ATM + 6
    (-6..6).each do |offset|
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
        last_price: curr_ce,
        open_price: prev_ce,
        high_price: [curr_ce, prev_ce].max,
        low_price: [curr_ce, prev_ce].min,
        previous_close: prev_ce,
        change: chg_ce,
        change_percent: chg_pct_ce,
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
        last_price: curr_pe,
        open_price: prev_pe,
        high_price: [curr_pe, prev_pe].max,
        low_price: [curr_pe, prev_pe].min,
        previous_close: prev_pe,
        change: chg_pe,
        change_percent: chg_pct_pe,
        volume: pe.volume.to_i > 0 ? pe.volume : rand(50_000..800_000),
        open_interest: pe.open_interest.to_i > 0 ? pe.open_interest : rand(1_000_000..6_000_000),
        implied_volatility: curr_pricing[:put_iv]
      )
      pe.save!
    end
  end

  # Checks if option strikes need recalibration (if strikes are missing or spot drifted away)
  def self.recalibrate_option_strikes_if_needed!(underlying)
    return if underlying.symbol.in?(["NIFTY 50", "BANKNIFTY", "SENSEX"]) && Instrument.where(underlying_symbol: underlying.symbol).exists?

    config = INDEX_CONFIG[underlying.symbol]
    return unless config

    spot = underlying.last_price.to_f
    step = config[:step]
    atm_strike = (spot / step.to_f).round * step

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

  # Updates options pricing continuously aligned with underlying spot and previous close
  def self.update_options_pricing!(target_symbols = ["SENSEX"])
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

        new_price = opt.call_option? ? curr_pricing[:call_price] : curr_pricing[:put_price]
        prev_price = opt.call_option? ? prev_pricing[:call_price] : prev_pricing[:put_price]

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

  # Returns live candlestick data from Yahoo Finance / MCX for TradingView Lightweight Charts
  def self.historical_candles(instrument, timeframe: "5m", count: 80)
    if instrument.exchange == "MCX" || instrument.try(:commodity?)
      candles = LiveMcxService.historical_candles(instrument, timeframe: timeframe, count: count)
      return candles if candles.any?
    end

    if YahooFinanceService::SYMBOL_MAP.key?(instrument.symbol)
      candles = YahooFinanceService.fetch_candles(instrument.symbol, timeframe: timeframe, count: count)
      return candles if candles.any?
    end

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

  # Fetches live India VIX value from exchange
  def self.live_india_vix
    now = Time.current
    if @last_vix_fetch_at && (now - @last_vix_fetch_at) < 10.seconds && @cached_vix.to_f > 0
      return @cached_vix.to_f
    end

    vix = YahooFinanceService.fetch_india_vix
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

  # Returns real-time 1-minute volume history across index constituents
  def self.live_1m_volume_history(underlying_symbol = "NIFTY 50", count: 25)
    now = Time.current
    @vol_cache ||= {}
    cache_entry = @vol_cache[underlying_symbol]
    if cache_entry && (now - cache_entry[:time]) < 6.seconds
      return cache_entry[:volumes]
    end

    heavyweights = case underlying_symbol
                   when "BANKNIFTY"
                     ["HDFCBANK", "ICICIBANK", "SBIN"]
                   when "SENSEX"
                     ["RELIANCE", "HDFCBANK", "ICICIBANK", "INFY", "LT", "TCS"]
                   else
                     ["RELIANCE", "HDFCBANK", "ICICIBANK", "INFY", "TCS"]
                   end

    threads = heavyweights.map do |sym|
      Thread.new { YahooFinanceService.fetch_candles(sym, timeframe: "1m", count: count) }
    end
    candles_by_hw = threads.map(&:value)

    volumes = Array.new(count, 0)
    count.times do |i|
      volumes[i] = candles_by_hw.map { |c| c[i] ? c[i][:volume].to_i : 0 }.sum
    end

    # If all volumes are 0 (e.g. during market closed or test environment), synthesize realistic baseline
    if volumes.all?(&:zero?)
      inst = Instrument.find_by(symbol: underlying_symbol)
      base_vol = inst&.volume.to_i > 0 ? (inst.volume.to_i / 375) : 85_000
      volumes = Array.new(count) { |i| (base_vol * (0.85 + (0.3 * rand))).round }
    end

    @vol_cache[underlying_symbol] = { time: now, volumes: volumes }
    volumes
  rescue StandardError => e
    Rails.logger.warn "live_1m_volume_history error for #{underlying_symbol}: #{e.message}"
    Array.new(count, 50_000)
  end
end
