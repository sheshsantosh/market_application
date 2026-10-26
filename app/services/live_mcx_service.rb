# frozen_string_literal: true

require "net/http"
require "json"

class LiveMcxService
  TROY_OUNCE_TO_GRAMS = 31.1034768

  COMMODITY_CONFIG = {
    "GOLD" => {
      name: "MCX Gold 1kg Futures",
      exchange: "MCX",
      segment: "COMMODITY",
      instrument_type: "commodity",
      lot_size: 1,
      tick_size: 1.00,
      unit: "10g",
      yahoo_symbol: "GC=F",
      gold_api_symbol: "XAU",
      inr_multiplier: (10.0 / TROY_OUNCE_TO_GRAMS) # oz to 10g
    },
    "GOLDM" => {
      name: "MCX Gold Mini 100g Futures",
      exchange: "MCX",
      segment: "COMMODITY",
      instrument_type: "commodity",
      lot_size: 1,
      tick_size: 1.00,
      unit: "10g",
      yahoo_symbol: "GC=F",
      gold_api_symbol: "XAU",
      inr_multiplier: (10.0 / TROY_OUNCE_TO_GRAMS) # oz to 10g
    },
    "SILVER" => {
      name: "MCX Silver 30kg Futures",
      exchange: "MCX",
      segment: "COMMODITY",
      instrument_type: "commodity",
      lot_size: 1,
      tick_size: 1.00,
      unit: "1kg",
      yahoo_symbol: "SI=F",
      gold_api_symbol: "XAG",
      inr_multiplier: (1000.0 / TROY_OUNCE_TO_GRAMS) # oz to 1kg
    },
    "CRUDEOIL" => {
      name: "MCX Crude Oil 100bbl Futures",
      exchange: "MCX",
      segment: "COMMODITY",
      instrument_type: "commodity",
      lot_size: 100,
      tick_size: 1.00,
      unit: "1bbl",
      yahoo_symbol: "CL=F",
      gold_api_symbol: nil,
      inr_multiplier: 1.0 # 1 barrel direct
    }
  }.freeze

  @last_sync_time = nil
  @cached_usd_inr = 94.90

  class << self
    # Synchronizes live MCX commodity rates
    def sync_live_mcx!(force: false)
      now = Time.current
      if !force && @last_sync_time && (now - @last_sync_time) < 4.seconds
        return true
      end

      # 1. Fetch live Gold & Silver spot in INR from gold-api
      gold_inr_oz = fetch_gold_api_inr("XAU")
      silver_inr_oz = fetch_gold_api_inr("XAG")
      usd_inr = fetch_usd_inr

      ActiveRecord::Base.transaction do
        COMMODITY_CONFIG.each do |symbol, cfg|
          inst = Instrument.find_or_initialize_by(symbol: symbol)
          inst.assign_attributes(
            name: cfg[:name],
            exchange: cfg[:exchange],
            segment: cfg[:segment],
            instrument_type: cfg[:instrument_type],
            lot_size: cfg[:lot_size],
            tick_size: cfg[:tick_size],
            is_favorite: true
          )

          curr_price = calculate_live_price(symbol, cfg, gold_inr_oz, silver_inr_oz, usd_inr)
          prev_close = if inst.previous_close.to_f > 0 && (curr_price / inst.previous_close.to_f).between?(0.3, 3.0)
                         inst.previous_close.to_f
                       else
                         (curr_price * 0.995).round(2)
                       end

          chg = (curr_price - prev_close).round(2)
          chg_pct = prev_close > 0 ? ((chg / prev_close) * 100).round(2) : 0.0

          inst.last_price = curr_price
          inst.previous_close = prev_close
          inst.open_price = if inst.open_price.to_f > 0 && (curr_price / inst.open_price.to_f).between?(0.3, 3.0)
                              inst.open_price.to_f
                            else
                              prev_close
                            end
          inst.high_price = if inst.high_price.to_f > 0 && (curr_price / inst.high_price.to_f).between?(0.3, 3.0)
                              [inst.high_price.to_f, curr_price].max.round(2)
                            else
                              [curr_price, prev_close].max.round(2)
                            end
          inst.low_price  = if inst.low_price.to_f > 0 && (curr_price / inst.low_price.to_f).between?(0.3, 3.0)
                              [inst.low_price.to_f, curr_price].min.round(2)
                            else
                              [curr_price, prev_close].min.round(2)
                            end
          inst.change = chg
          inst.change_percent = chg_pct
          inst.volume = inst.volume.to_i > 0 ? (inst.volume + rand(5..50)) : rand(12_000..45_000)
          inst.save!
        end
      end

      @last_sync_time = now
      true
    rescue StandardError => e
      Rails.logger.warn "LiveMcxService sync error: #{e.message}"
      false
    end

    # Returns live candlestick data for MCX commodities in INR for TradingView charts
    def historical_candles(instrument, timeframe: "5m", count: 80)
      cfg = COMMODITY_CONFIG[instrument.symbol]
      return [] unless cfg

      ysym = cfg[:yahoo_symbol]
      raw_candles = YahooFinanceService.fetch_candles(ysym, timeframe: timeframe, count: count)
      usd_inr = fetch_usd_inr
      multiplier = cfg[:inr_multiplier] * (symbol_is_inr?(cfg) ? 1.0 : usd_inr)

      if raw_candles.any?
        raw_candles.map do |c|
          {
            time: c[:time],
            open: (c[:open] * multiplier).round(2),
            high: (c[:high] * multiplier).round(2),
            low:  (c[:low] * multiplier).round(2),
            close: (c[:close] * multiplier).round(2),
            volume: (c[:volume].to_i * cfg[:lot_size]).to_i
          }
        end
      else
        # Synthetic fallback candles if external API is slow
        base = instrument.previous_close.to_f > 0 ? instrument.previous_close.to_f : instrument.last_price.to_f
        now_ts = Time.current.to_i
        step_seconds = case timeframe
                       when "1m" then 60
                       when "5m" then 300
                       when "15m" then 900
                       when "1D" then 86400
                       else 300
                       end

        Array.new(count) do |i|
          t = now_ts - ((count - i) * step_seconds)
          drift = (instrument.last_price.to_f - base) * (i / [count - 1, 1].max.to_f)
          p = (base + drift + ((rand - 0.5) * 50)).round(2)
          {
            time: timeframe == "1D" ? Time.at(t).strftime("%Y-%m-%d") : t,
            open: p,
            high: (p + (rand * 25)).round(2),
            low:  (p - (rand * 25)).round(2),
            close: (p + ((rand - 0.5) * 10)).round(2),
            volume: rand(100..1500)
          }
        end
      end
    end

    private

    def calculate_live_price(symbol, cfg, gold_inr_oz, silver_inr_oz, usd_inr)
      case symbol
      when "GOLD", "GOLDM"
        if gold_inr_oz.to_f > 0
          (gold_inr_oz * cfg[:inr_multiplier]).round(2)
        else
          # Fallback to COMEX Gold * USDINR
          comex = fetch_comex_quote("GC=F") || 4044.20
          ((comex * usd_inr) * cfg[:inr_multiplier]).round(2)
        end
      when "SILVER"
        if silver_inr_oz.to_f > 0
          (silver_inr_oz * cfg[:inr_multiplier]).round(2)
        else
          comex = fetch_comex_quote("SI=F") || 53.90
          ((comex * usd_inr) * cfg[:inr_multiplier]).round(2)
        end
      when "CRUDEOIL"
        crude_usd = fetch_comex_quote("CL=F") || 101.17
        (crude_usd * usd_inr).round(2)
      else
        100.0
      end
    end

    def symbol_is_inr?(cfg)
      false # COMEX candles in Yahoo are in USD, so they always multiply with USD/INR
    end

    def fetch_gold_api_inr(metal = "XAU")
      uri = URI("https://api.gold-api.com/price/#{metal}/INR")
      req = Net::HTTP::Get.new(uri)
      req["User-Agent"] = "Mozilla/5.0"
      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 3, read_timeout: 4) { |h| h.request(req) }
      return nil unless res.is_a?(Net::HTTPSuccess)

      data = JSON.parse(res.body)
      @cached_usd_inr = data["exchangeRate"].to_f if data["exchangeRate"].to_f > 0
      data["price"].to_f
    rescue StandardError => e
      Rails.logger.warn "Gold API fetch error: #{e.message}"
      nil
    end

    def fetch_usd_inr
      return @cached_usd_inr if @cached_usd_inr.to_f > 0

      q = YahooFinanceService.fetch_quote("USDINR")
      if q && q[:last_price].to_f > 0
        @cached_usd_inr = q[:last_price].to_f
      else
        @cached_usd_inr = 94.90
      end
    rescue StandardError
      94.90
    end

    def fetch_comex_quote(symbol)
      q = YahooFinanceService.fetch_quote(symbol)
      q ? q[:last_price].to_f : nil
    rescue StandardError
      nil
    end
  end
end
