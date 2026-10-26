require "net/http"
require "json"

class LiveOptionChainService
  INDEX_SLUGS = {
    "NIFTY 50"  => { slug: "nifty", step: 50, lot_size: 25, prefix: "NIFTY", name: "Nifty 50", exchange: "NSE" },
    "BANKNIFTY" => { slug: "nifty-bank", step: 100, lot_size: 15, prefix: "BANKNIFTY", name: "Nifty Bank", exchange: "NSE" },
    "SENSEX"    => { slug: "sp-bse-sensex", step: 100, lot_size: 10, prefix: "SENSEX", name: "BSE Sensex", exchange: "BSE" }
  }.freeze

  @last_sync_times = {}

  def self.fetch_live_chain(underlying_symbol)
    config = INDEX_SLUGS[underlying_symbol]
    return nil unless config

    uri = URI("https://groww.in/v1/api/option_chain_service/v1/option_chain/derivatives/#{config[:slug]}")
    req = Net::HTTP::Get.new(uri)
    req["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    req["Accept"] = "application/json"

    res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 8, read_timeout: 10) do |http|
      http.request(req)
    end

    return nil unless res.is_a?(Net::HTTPSuccess)
    JSON.parse(res.body)
  rescue StandardError => e
    Rails.logger.warn "LiveOptionChainService fetch error for #{underlying_symbol}: #{e.message}"
    nil
  end

  def self.sync_index_options!(underlying_symbol, force: false)
    config = INDEX_SLUGS[underlying_symbol]
    return false unless config

    now = Time.current
    last_sync = @last_sync_times[underlying_symbol]
    if !force && last_sync && (now - last_sync) < 4.seconds
      return true
    end

    data = fetch_live_chain(underlying_symbol)
    return false unless data

    # 1. Update Underlying Spot Quote from Exchange Feed
    underlying = Instrument.find_by(symbol: underlying_symbol)
    if underlying && (live_price = data["livePrice"])
      underlying.last_price = live_price["value"].to_f
      underlying.previous_close = (live_price["close"] || underlying.last_price).to_f
      underlying.open_price = (live_price["open"] || underlying.previous_close).to_f
      underlying.high_price = (live_price["high"] || underlying.last_price).to_f
      underlying.low_price = (live_price["low"] || underlying.last_price).to_f
      underlying.change = live_price["dayChange"].to_f
      underlying.change_percent = live_price["dayChangePerc"].to_f
      underlying.save!
    end

    chains = data.dig("optionChain", "optionChains") || []
    return false if chains.empty?

    current_expiry_str = data.dig("optionChain", "expiryDetailsDto", "currentExpiry")
    expiry_date = current_expiry_str.present? ? Date.parse(current_expiry_str) : Date.current + 7.days

    spot = underlying ? underlying.last_price.to_f : (data.dig("livePrice", "value") || 22800.0).to_f
    step = config[:step]
    atm_strike = (spot / step.to_f).round * step
    strike_range = ((atm_strike - (8 * step))..(atm_strike + (8 * step)))

    # Clean up out-of-range options that have no orders or positions
    Instrument.where(underlying_symbol: underlying_symbol)
              .where("strike_price < ? OR strike_price > ?", atm_strike - (10 * step), atm_strike + (10 * step))
              .find_each do |opt|
      opt.destroy if opt.orders.none? && opt.positions.none? && opt.holdings.none?
    end

    exchange = config[:exchange] || "NSE"

    ActiveRecord::Base.transaction do
      chains.each do |item|
        strike = (item["strikePrice"].to_f / 100.0).round
        next unless strike_range.cover?(strike)

        # 1. Call Option (CE)
        if (ce_data = item["callOption"]) && ce_data["ltp"].to_f > 0
          ce_sym = "#{config[:prefix]} #{strike} CE"
          ce = Instrument.find_or_initialize_by(symbol: ce_sym)

          ltp = ce_data["ltp"].to_f
          prev_close = (ce_data["close"] || ltp).to_f
          chg = ce_data["dayChange"] ? ce_data["dayChange"].to_f : (ltp - prev_close).round(2)
          chg_pct = ce_data["dayChangePerc"] ? ce_data["dayChangePerc"].to_f : (prev_close > 0 ? ((chg / prev_close) * 100).round(2) : 0.0)

          ce.assign_attributes(
            name: "#{config[:name]} #{strike} Call",
            exchange: exchange,
            instrument_type: "option_ce",
            segment: "OPTIDX",
            lot_size: config[:lot_size],
            tick_size: 0.05,
            strike_price: strike,
            expiry_date: expiry_date,
            underlying_symbol: underlying_symbol,
            last_price: ltp,
            previous_close: prev_close,
            open_price: (ce_data["open"] || prev_close).to_f,
            high_price: (ce_data["high"] || [ltp, prev_close].max).to_f,
            low_price: (ce_data["low"] || [ltp, prev_close].min).to_f,
            change: chg,
            change_percent: chg_pct,
            volume: ce_data["volume"].to_i,
            open_interest: ce_data["openInterest"].to_i,
            implied_volatility: 14.2
          )
          ce.save!
        end

        # 2. Put Option (PE)
        if (pe_data = item["putOption"]) && pe_data["ltp"].to_f > 0
          pe_sym = "#{config[:prefix]} #{strike} PE"
          pe = Instrument.find_or_initialize_by(symbol: pe_sym)

          ltp = pe_data["ltp"].to_f
          prev_close = (pe_data["close"] || ltp).to_f
          chg = pe_data["dayChange"] ? pe_data["dayChange"].to_f : (ltp - prev_close).round(2)
          chg_pct = pe_data["dayChangePerc"] ? pe_data["dayChangePerc"].to_f : (prev_close > 0 ? ((chg / prev_close) * 100).round(2) : 0.0)

          pe.assign_attributes(
            name: "#{config[:name]} #{strike} Put",
            exchange: exchange,
            instrument_type: "option_pe",
            segment: "OPTIDX",
            lot_size: config[:lot_size],
            tick_size: 0.05,
            strike_price: strike,
            expiry_date: expiry_date,
            underlying_symbol: underlying_symbol,
            last_price: ltp,
            previous_close: prev_close,
            open_price: (pe_data["open"] || prev_close).to_f,
            high_price: (pe_data["high"] || [ltp, prev_close].max).to_f,
            low_price: (pe_data["low"] || [ltp, prev_close].min).to_f,
            change: chg,
            change_percent: chg_pct,
            volume: pe_data["volume"].to_i,
            open_interest: pe_data["openInterest"].to_i,
            implied_volatility: 14.2
          )
          pe.save!
        end
      end
    end

    @last_sync_times[underlying_symbol] = now
    true
  end
end
