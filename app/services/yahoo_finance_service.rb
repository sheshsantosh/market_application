require "net/http"
require "uri"
require "json"

class YahooFinanceService
  BASE_URL = "https://query1.finance.yahoo.com/v8/finance/chart"

  SYMBOL_MAP = {
    "NIFTY 50"   => "^NSEI",
    "SENSEX"     => "^BSESN",
    "BANKNIFTY"  => "^NSEBANK",
    "INDIA VIX"  => "^INDIAVIX",
    "GOLD"       => "GC=F",
    "GOLDM"      => "GC=F",
    "SILVER"     => "SI=F",
    "CRUDEOIL"   => "CL=F",
    "USDINR"     => "USDINR=X",
    "RELIANCE"   => "RELIANCE.NS",
    "HDFCBANK"   => "HDFCBANK.NS",
    "ICICIBANK"  => "ICICIBANK.NS",
    "INFY"       => "INFY.NS",
    "TCS"        => "TCS.NS",
    "ITC"        => "ITC.NS",
    "LT"         => "LT.NS",
    "SBIN"       => "SBIN.NS",
    "BHARTIARTL" => "BHARTIARTL.NS",
    "TATAMOTORS" => "TATAMOTORS.NS"
  }.freeze

  def self.yahoo_symbol(symbol)
    SYMBOL_MAP[symbol] || (symbol.include?("=") || symbol.start_with?("^") || symbol.end_with?(".NS", ".BO") ? symbol : "#{symbol}.NS")
  end

  # Returns live quote metadata for a given symbol
  def self.fetch_quote(symbol)
    ysym = yahoo_symbol(symbol)
    encoded = CGI.escape(ysym)
    uri = URI("#{BASE_URL}/#{encoded}?interval=1d&range=1d")

    data = get_json(uri)
    return nil unless data

    chart = data.dig("chart", "result", 0)
    return nil unless chart

    meta = chart["meta"] || {}
    ltp = (meta["regularMarketPrice"] || meta["chartPreviousClose"]).to_f
    prev_close = (meta["chartPreviousClose"] || ltp).to_f
    change = (ltp - prev_close).round(2)
    change_pct = prev_close > 0 ? ((change / prev_close) * 100).round(2) : 0.0

    quotes = chart.dig("indicators", "quote", 0) || {}
    high = quotes["high"]&.compact&.max&.to_f || meta["regularMarketDayHigh"]&.to_f || ltp
    low  = quotes["low"]&.compact&.min&.to_f || meta["regularMarketDayLow"]&.to_f || ltp
    open_p = quotes["open"]&.compact&.first&.to_f || prev_close
    volume = (quotes["volume"]&.compact&.sum || meta["regularMarketVolume"] || 0).to_i

    {
      symbol: symbol,
      yahoo_symbol: ysym,
      last_price: ltp.round(2),
      previous_close: prev_close.round(2),
      open_price: open_p.round(2),
      high_price: high.round(2),
      low_price: low.round(2),
      change: change,
      change_percent: change_pct,
      volume: volume
    }
  rescue StandardError => e
    Rails.logger.warn "YahooFinanceService fetch_quote error for #{symbol}: #{e.message}"
    nil
  end

  def self.fetch_india_vix
    quote = fetch_quote("INDIA VIX")
    if quote && quote[:last_price].to_f > 0
      quote[:last_price].to_f
    else
      16.85
    end
  rescue StandardError => e
    Rails.logger.warn "YahooFinanceService fetch_india_vix error: #{e.message}"
    16.85
  end

  # Concurrent batch fetch for multiple symbols
  def self.fetch_all_quotes(symbols = SYMBOL_MAP.keys)
    results = {}
    threads = symbols.map do |sym|
      Thread.new do
        quote = fetch_quote(sym)
        results[sym] = quote if quote
      end
    end
    threads.each(&:join)
    results
  end

  # Fetches historical candles formatted for TradingView Lightweight Charts
  def self.fetch_candles(symbol, timeframe: "5m", count: 80)
    ysym = yahoo_symbol(symbol)
    interval, range = case timeframe
                      when "1m" then ["1m", "1d"]
                      when "5m" then ["5m", "5d"]
                      when "15m" then ["15m", "5d"]
                      when "1D" then ["1d", "1mo"]
                      else ["5m", "5d"]
                      end

    encoded = CGI.escape(ysym)
    uri = URI("#{BASE_URL}/#{encoded}?interval=#{interval}&range=#{range}")

    data = get_json(uri)
    return [] unless data

    chart = data.dig("chart", "result", 0)
    return [] unless chart

    timestamps = chart["timestamp"] || []
    quotes = chart.dig("indicators", "quote", 0) || {}
    opens   = quotes["open"] || []
    highs   = quotes["high"] || []
    lows    = quotes["low"] || []
    closes  = quotes["close"] || []
    volumes = quotes["volume"] || []

    candles = []
    timestamps.each_with_index do |ts, i|
      o = opens[i]
      h = highs[i]
      l = lows[i]
      c = closes[i]
      v = volumes[i]

      next if o.nil? || c.nil?

      time_val = if timeframe == "1D"
                   Time.at(ts).strftime("%Y-%m-%d")
                 else
                   ts.to_i
                 end

      candles << {
        time: time_val,
        open: o.to_f.round(2),
        high: (h || [o, c].max).to_f.round(2),
        low: (l || [o, c].min).to_f.round(2),
        close: c.to_f.round(2),
        volume: (v || 0).to_i
      }
    end

    candles.last(count)
  rescue StandardError => e
    Rails.logger.warn "YahooFinanceService fetch_candles error for #{symbol}: #{e.message}"
    []
  end

  private

  def self.get_json(uri)
    req = Net::HTTP::Get.new(uri)
    req["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    req["Accept"] = "application/json"

    res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 4, read_timeout: 6) do |http|
      http.request(req)
    end

    return nil unless res.is_a?(Net::HTTPSuccess)
    JSON.parse(res.body)
  rescue StandardError => e
    Rails.logger.warn "YahooFinance HTTP error for #{uri}: #{e.message}"
    nil
  end
end

