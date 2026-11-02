# frozen_string_literal: true

require "net/http"
require "json"

class LiveOptionChainService
  INDEX_CONFIG = {
    "NIFTY 50"  => { step: 50, lot_size: 65, prefix: "NIFTY", name: "Nifty 50", exchange: "NSE" },
    "SENSEX"    => { step: 100, lot_size: 20, prefix: "SENSEX", name: "BSE Sensex", exchange: "BSE" }
  }.freeze

  @last_sync_times = {}

  def self.fetch_live_chain(underlying_symbol)
    GrowwMarketFeedService.fetch_option_chain(underlying_symbol)
  end

  def self.sync_index_options!(underlying_symbol, force: false)
    config = INDEX_CONFIG[underlying_symbol]
    return false unless config

    now = Time.current
    last_sync = @last_sync_times[underlying_symbol]
    if !force && last_sync && (now - last_sync) < 5.seconds
      return true
    end

    data = fetch_live_chain(underlying_symbol)
    return false unless data

    underlying = Instrument.find_by(symbol: underlying_symbol)
    return false unless underlying

    # 1. Update Underlying Spot Quote directly from the live feed
    if (live_price = data["livePrice"]) && live_price["value"].to_f > 0
      spot_val = live_price["value"].to_f
      prev_close = (live_price["close"] || spot_val).to_f
      day_chg = (live_price["dayChange"] || (spot_val - prev_close)).to_f.round(2)
      day_chg_pct = (live_price["dayChangePerc"] || (prev_close > 0 ? ((day_chg / prev_close) * 100) : 0.0)).to_f.round(2)

      underlying.assign_attributes(
        last_price: spot_val,
        previous_close: prev_close,
        open_price: (live_price["open"] || prev_close).to_f,
        high_price: (live_price["high"] || spot_val).to_f,
        low_price: (live_price["low"] || spot_val).to_f,
        change: day_chg,
        change_percent: day_chg_pct
      )
      underlying.save!
    end

    chains = data.dig("optionChain", "optionChains") || []
    return false if chains.empty?

    current_expiry_str = data.dig("optionChain", "expiryDetailsDto", "currentExpiry")
    expiry_date = current_expiry_str.present? ? (Date.parse(current_expiry_str) rescue (Date.current + 7.days)) : (Date.current + 7.days)

    spot = underlying.last_price.to_f
    step = config[:step]
    atm_strike = (spot / step.to_f).round * step
    strike_range = ((atm_strike - (12 * step))..(atm_strike + (12 * step)))

    vix_val = Instrument.find_by(symbol: "INDIA VIX")&.last_price.to_f.presence || 15.62
    base_iv = vix_val / 100.0

    exchange = config[:exchange] || "NSE"

    ActiveRecord::Base.transaction do
      chains.each do |item|
        strike = (item["strikePrice"].to_f / 100.0).round
        next unless strike_range.cover?(strike)

        # 1. Call Option (CE)
        if (ce_data = item["callOption"]) && (ce_data["ltp"].to_f > 0 || ce_data["close"].to_f > 0)
          ce_sym = "#{config[:prefix]} #{strike} CE"
          ce = Instrument.find_or_initialize_by(symbol: ce_sym)

          ltp = ce_data["ltp"].to_f > 0 ? ce_data["ltp"].to_f : ce_data["close"].to_f
          prev_close = (ce_data["close"] || ltp).to_f
          chg = ce_data["dayChange"] ? ce_data["dayChange"].to_f : (ltp - prev_close).round(2)
          chg_pct = ce_data["dayChangePerc"] ? ce_data["dayChangePerc"].to_f : (prev_close > 0 ? ((chg / prev_close) * 100).round(2) : 0.0)
          ce_iv = (OptionsPricingService.skewed_iv(spot: spot, strike: strike, option_type: :ce, base_iv: base_iv) * 100.0).round(2)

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
            high_price: (ce_data["high"] || ltp).to_f,
            low_price: (ce_data["low"] || ltp).to_f,
            change: chg.round(2),
            change_percent: chg_pct.round(2),
            volume: ce_data["volume"].to_i,
            open_interest: ce_data["openInterest"].to_i,
            implied_volatility: ce_iv
          )
          ce.save!
        end

        # 2. Put Option (PE)
        if (pe_data = item["putOption"]) && (pe_data["ltp"].to_f > 0 || pe_data["close"].to_f > 0)
          pe_sym = "#{config[:prefix]} #{strike} PE"
          pe = Instrument.find_or_initialize_by(symbol: pe_sym)

          ltp = pe_data["ltp"].to_f > 0 ? pe_data["ltp"].to_f : pe_data["close"].to_f
          prev_close = (pe_data["close"] || ltp).to_f
          chg = pe_data["dayChange"] ? pe_data["dayChange"].to_f : (ltp - prev_close).round(2)
          chg_pct = pe_data["dayChangePerc"] ? pe_data["dayChangePerc"].to_f : (prev_close > 0 ? ((chg / prev_close) * 100).round(2) : 0.0)
          pe_iv = (OptionsPricingService.skewed_iv(spot: spot, strike: strike, option_type: :pe, base_iv: base_iv) * 100.0).round(2)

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
            high_price: (pe_data["high"] || ltp).to_f,
            low_price: (pe_data["low"] || ltp).to_f,
            change: chg.round(2),
            change_percent: chg_pct.round(2),
            volume: pe_data["volume"].to_i,
            open_interest: pe_data["openInterest"].to_i,
            implied_volatility: pe_iv
          )
          pe.save!
        end
      end
    end

    @last_sync_times[underlying_symbol] = now
    true
  end
end
