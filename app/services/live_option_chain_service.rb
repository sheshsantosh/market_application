# frozen_string_literal: true

require "net/http"
require "json"

class LiveOptionChainService
  INDEX_CONFIG = {
    "NIFTY 50"  => { step: 50, lot_size: 65, prefix: "NIFTY", name: "Nifty 50", exchange: "NSE" },
    "SENSEX"    => { step: 100, lot_size: 20, prefix: "SENSEX", name: "BSE Sensex", exchange: "BSE" }
  }.freeze

  PUBLIC_FEED_SLUGS = {
    "NIFTY 50" => "nifty",
    "SENSEX"   => "sp-bse-sensex"
  }.freeze

  @last_sync_times = {}
  @last_exchange_sync_at = nil

  def self.live_feed_recent?
    return false if Rails.env.test?
    if FyersService.authenticated? && FyersService.last_successful_fetch_at
      return true if (Time.current - FyersService.last_successful_fetch_at) < 30.seconds
    end
    last_sync = Rails.cache.read("last_exchange_feed_sync_at") || @last_exchange_sync_at
    last_sync.present? && (Time.current - last_sync) < 60.seconds
  end

  def self.fetch_live_chain(underlying_symbol)
    FyersService.fetch_option_chain(underlying_symbol)
  end

  def self.sync_index_options!(underlying_symbol, force: false)
    config = INDEX_CONFIG[underlying_symbol]
    return false unless config

    now = Time.current
    last_sync = @last_sync_times[underlying_symbol]
    if !force && last_sync && (now - last_sync) < 3.seconds
      return true
    end

    underlying = Instrument.find_by(symbol: underlying_symbol)
    return false unless underlying

    # 1. Synchronize from FYERS API v3 if authenticated
    if FyersService.authenticated?
      fyers_synced = sync_from_fyers!(underlying_symbol)
      if fyers_synced
        @last_sync_times[underlying_symbol] = now
        return true
      end
    end

    # 2. Live Exchange Feed Fallback (Free real-time NSE/BSE quotes & option chain)
    exchange_synced = sync_from_exchange_feed!(underlying_symbol)
    if exchange_synced
      @last_sync_times[underlying_symbol] = now
      return true
    end

    # 3. Local Index Option Generator Fallback (when completely offline)
    MarketDataService.generate_options_for_index!(underlying)
    MarketDataService.update_options_pricing!([underlying_symbol])
    @last_sync_times[underlying_symbol] = now
    true
  end

  # Synchronizes live option chain from official public exchange stream (NSE/BSE)
  def self.sync_from_exchange_feed!(underlying_symbol)
    slug = PUBLIC_FEED_SLUGS[underlying_symbol]
    return false unless slug

    uri = URI("https://groww.in/v1/api/option_chain_service/v1/option_chain/derivatives/#{slug}")
    req = Net::HTTP::Get.new(uri)
    req["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    req["Accept"] = "application/json"

    res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 4, read_timeout: 5) do |http|
      http.request(req)
    end
    return false unless res.is_a?(Net::HTTPSuccess)

    json = JSON.parse(res.body) rescue nil
    return false unless json

    underlying = Instrument.find_by(symbol: underlying_symbol)
    return false unless underlying

    config = INDEX_CONFIG[underlying_symbol]
    return false unless config

    # 1. Update Underlying Spot Quote
    live = json["livePrice"]
    if live && live["value"].to_f > 0
      spot_val = live["value"].to_f.round(2)
      day_chg = live["dayChange"].to_f.round(2)
      day_chg_pct = live["dayChangePerc"].to_f.round(2)
      prev_close = (live["close"] || (spot_val - day_chg)).to_f.round(2)

      underlying.assign_attributes(
        last_price: spot_val,
        previous_close: prev_close > 0 ? prev_close : spot_val,
        open_price: (live["open"] || prev_close).to_f.round(2),
        high_price: (live["high"] || spot_val).to_f.round(2),
        low_price: (live["low"] || spot_val).to_f.round(2),
        change: day_chg,
        change_percent: day_chg_pct,
        volume: live["volume"].to_i
      )
      underlying.save!
    end

    # 2. Extract Option Chain contracts around ATM
    chains = json.dig("optionChain", "optionChains") || []
    return false if chains.empty?

    step = config[:step]
    spot = underlying.last_price.to_f
    atm_strike = (spot / step.to_f).round * step
    min_strike = atm_strike - (10 * step)
    max_strike = atm_strike + (10 * step)
    target_date = underlying.expiry_date || FyersService.target_weekly_expiry(underlying_symbol)

    existing_map = Instrument.where(underlying_symbol: underlying_symbol).index_by(&:symbol)

    ActiveRecord::Base.transaction do
      chains.each do |c|
        raw_strike = c["strikePrice"].to_f
        strike = (raw_strike > 100_000 ? (raw_strike / 100.0) : raw_strike).round
        next if strike < min_strike || strike > max_strike

        [
          ["CE", "Call", "option_ce", c["callOption"]],
          ["PE", "Put",  "option_pe", c["putOption"]]
        ].each do |opt_type, label, inst_type, opt_data|
          next unless opt_data

          sym = "#{config[:prefix]} #{strike} #{opt_type}"
          inst = existing_map[sym] || Instrument.new(symbol: sym)

          raw_ltp = opt_data["ltp"].to_f
          if raw_ltp <= 0
            # Never overwrite an existing valid option price with 0.0 during a feed glitch
            next unless inst.persisted? && inst.last_price.to_f > 0
            ltp = inst.last_price.to_f
          else
            ltp = raw_ltp
          end

          chg = opt_data["dayChange"].to_f.round(2)
          pct = opt_data["dayChangePerc"].to_f.round(2)
          p_close = (opt_data["close"] || (ltp - chg)).to_f.round(2)

          inst.assign_attributes(
            name: "#{config[:name]} #{strike} #{label}",
            exchange: config[:exchange] || "NSE",
            instrument_type: inst_type,
            segment: "OPTIDX",
            lot_size: config[:lot_size],
            tick_size: 0.05,
            strike_price: strike,
            expiry_date: target_date,
            underlying_symbol: underlying_symbol,
            last_price: ltp,
            previous_close: p_close > 0 ? p_close : ltp,
            change: chg,
            change_percent: pct,
            volume: opt_data["totalBuyQty"].to_i + opt_data["totalSellQty"].to_i,
            open_interest: opt_data["openInterest"].to_i,
            implied_volatility: 14.5
          )
          inst.save!
        end
      end
    end

    @last_exchange_sync_at = Time.current
    Rails.cache.write("last_exchange_feed_sync_at", @last_exchange_sync_at)
    true
  rescue StandardError => e
    Rails.logger.warn "sync_from_exchange_feed! error for #{underlying_symbol}: #{e.message}"
    false
  end

  # Synchronizes live option chain and spot quotes from FYERS API v3
  def self.sync_from_fyers!(underlying_symbol)
    return false unless FyersService.authenticated?

    raw = FyersService.fetch_option_chain(underlying_symbol, strikecount: 25)
    return false unless raw && raw["s"] == "ok" && raw["data"]

    data = raw["data"]
    options_chain = data["optionsChain"] || []
    return false if options_chain.empty?

    underlying = Instrument.find_by(symbol: underlying_symbol)
    return false unless underlying

    config = INDEX_CONFIG[underlying_symbol]
    return false unless config

    # 1. Update Underlying Spot Quote if present in optionsChain (strike_price == -1)
    spot_item = options_chain.find { |o| o["strike_price"].to_i == -1 || o["option_type"].to_s.empty? }
    if spot_item
      spot_val = (spot_item["ltp"].to_f > 0 ? spot_item["ltp"] : spot_item["fp"]).to_f
      if spot_val > 0
        day_chg = (spot_item["ltpch"] || spot_item["fpch"]).to_f.round(2)
        day_chg_pct = (spot_item["ltpchp"] || spot_item["fpchp"]).to_f.round(2)
        prev_close = (spot_val - day_chg).round(2)

        underlying.assign_attributes(
          last_price: spot_val,
          previous_close: prev_close > 0 ? prev_close : spot_val,
          change: day_chg,
          change_percent: day_chg_pct
        )
        underlying.save!
      end
    end

    # 2. Update India VIX if returned in FYERS response
    if (vix_data = data["indiavixData"]) && vix_data["ltp"].to_f > 0
      vix_inst = Instrument.find_or_initialize_by(symbol: "INDIA VIX")
      vix_inst.assign_attributes(
        name: "India VIX Volatility Index",
        exchange: "NSE",
        instrument_type: "index",
        segment: "INDICES",
        lot_size: 1,
        last_price: vix_data["ltp"].to_f,
        change: vix_data["ltpch"].to_f,
        change_percent: vix_data["ltpchp"].to_f
      )
      vix_inst.save! rescue nil
    end

    # 3. Dynamic Weekly Expiry date directly from FYERS
    expiry_date = FyersService.target_weekly_expiry(underlying_symbol, data: data)

    # 4. Upsert option instruments
    existing_map = Instrument.where(underlying_symbol: underlying_symbol).index_by(&:symbol)
    ActiveRecord::Base.transaction do
      options_chain.each do |item|
        strike = item["strike_price"].to_f
        next if strike <= 0

        opt_type = item["option_type"].to_s.upcase
        next unless %w[CE PE].include?(opt_type)

        inst_type = opt_type == "CE" ? "option_ce" : "option_pe"
        sym = "#{config[:prefix]} #{strike.to_i} #{opt_type}"
        inst = existing_map[sym] || Instrument.new(symbol: sym)

        raw_ltp = item["ltp"].to_f
        bid = item["bid"].to_f
        ask = item["ask"].to_f
        ltp = if raw_ltp > 0
                raw_ltp
              elsif bid > 0
                bid
              elsif ask > 0
                ask
              elsif inst.persisted? && inst.last_price.to_f > 0
                inst.last_price.to_f
              else
                next
              end

        chg = item["ltpch"].to_f.round(2)
        chg_pct = item["ltpchp"].to_f.round(2)
        prev_close = (ltp - chg).round(2)

        greeks = item["greeks"] || {}
        iv_val = greeks["iv"].to_f > 0 ? greeks["iv"].to_f : (item["iv"].to_f > 0 ? item["iv"].to_f : 15.5)

        inst.assign_attributes(
          name: "#{config[:name]} #{strike.to_i} #{opt_type == 'CE' ? 'Call' : 'Put'}",
          exchange: config[:exchange] || "NSE",
          instrument_type: inst_type,
          segment: "OPTIDX",
          lot_size: config[:lot_size],
          tick_size: 0.05,
          strike_price: strike,
          expiry_date: expiry_date,
          underlying_symbol: underlying_symbol,
          last_price: ltp,
          previous_close: prev_close > 0 ? prev_close : ltp,
          change: chg,
          change_percent: chg_pct,
          volume: item["volume"].to_i,
          open_interest: item["oi"].to_i,
          implied_volatility: iv_val
        )
        inst.save!
      end
    end

    true
  rescue StandardError => e
    Rails.logger.warn "sync_from_fyers! error for #{underlying_symbol}: #{e.message}"
    false
  end
end
