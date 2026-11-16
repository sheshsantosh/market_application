# frozen_string_literal: true

class TradingHoursService
  # Official Indian Stock Exchange (NSE & BSE) Live Market Session: 09:15 AM - 03:30 PM IST (Mon-Fri)
  EXCHANGE_OPEN_HOUR  = 9
  EXCHANGE_OPEN_MIN   = 15
  EXCHANGE_CLOSE_HOUR = 15
  EXCHANGE_CLOSE_MIN  = 30

  # Indices (NIFTY 50, SENSEX) Continuous Scalping Session (Mon-Fri)
  # Trading open strictly 09:30 AM - 03:15 PM IST (Auto square-off at 3:15 PM, No Trade Restrictions)
  INDICES_MARKET_OPEN_HOUR  = 9
  INDICES_MARKET_OPEN_MIN   = 30
  INDICES_MARKET_CLOSE_HOUR = 15
  INDICES_MARKET_CLOSE_MIN  = 15

  # Scalper Rules (NIFTY 50: +8 / -5 | SENSEX: +20 / -15)
  TARGET_POINTS        = 8.0
  SL_POINTS            = 5.0
  SENSEX_TARGET_POINTS = 20.0
  SENSEX_SL_POINTS     = 15.0
  MAX_DAILY_TRADES     = nil # No restrictions on trades

  def self.sensex_underlying?(underlying)
    underlying.to_s.upcase.include?("SENSEX")
  end

  def self.target_points_for(underlying = "NIFTY 50")
    sensex_underlying?(underlying) ? SENSEX_TARGET_POINTS : TARGET_POINTS
  end

  def self.sl_points_for(underlying = "NIFTY 50")
    sensex_underlying?(underlying) ? SENSEX_SL_POINTS : SL_POINTS
  end
  MIN_OPTION_PREMIUM_FOR_SL = 5.0 # Quality filter

  class << self
    def current_time_ist
      Time.current.in_time_zone("Asia/Kolkata")
    end

    def weekend?(time = current_time_ist)
      t = time.in_time_zone("Asia/Kolkata")
      t.saturday? || t.sunday?
    end

    # Checks if Indian stock exchanges (NSE & BSE) are open for live trading:
    # 09:15 AM - 03:30 PM IST (Mon-Fri)
    def in_exchange_hours?(time = current_time_ist)
      return false if weekend?(time)

      t = time.in_time_zone("Asia/Kolkata")
      total_sec = (t.hour * 3600) + (t.min * 60) + t.sec

      open_sec  = (EXCHANGE_OPEN_HOUR * 3600) + (EXCHANGE_OPEN_MIN * 60)   # 09:15:00
      close_sec = (EXCHANGE_CLOSE_HOUR * 3600) + (EXCHANGE_CLOSE_MIN * 60) # 15:30:00

      total_sec >= open_sec && total_sec <= close_sec
    end

    # Checks if current time is within Nifty and Sensex strict scalper trading window:
    # 09:30 AM - 03:15 PM IST (Mon-Fri)
    def in_indices_trading_window?(time = current_time_ist)
      return false if weekend?(time)

      t = time.in_time_zone("Asia/Kolkata")
      total_sec = (t.hour * 3600) + (t.min * 60) + t.sec

      open_sec  = (INDICES_MARKET_OPEN_HOUR * 3600) + (INDICES_MARKET_OPEN_MIN * 60)   # 09:30:00
      close_sec = (INDICES_MARKET_CLOSE_HOUR * 3600) + (INDICES_MARKET_CLOSE_MIN * 60) # 15:15:00

      total_sec >= open_sec && total_sec <= close_sec
    end

    # Checks if current time is outside the active trading window
    def outside_trading_window?(time = current_time_ist)
      !in_indices_trading_window?(time)
    end

    # Checks if market session has ended (after 3:15 PM IST)
    def after_market_close?(time = current_time_ist)
      t = time.in_time_zone("Asia/Kolkata")
      return true if t.saturday? || t.sunday?

      total_sec = (t.hour * 3600) + (t.min * 60) + t.sec
      close_sec = (INDICES_MARKET_CLOSE_HOUR * 3600) + (INDICES_MARKET_CLOSE_MIN * 60) # 15:15:00
      total_sec > close_sec
    end

    # Strict Day-of-Week Index Schedule:
    # Monday, Tuesday, Friday ➔ NIFTY 50
    # Wednesday, Thursday    ➔ SENSEX
    def scheduled_index_for_day(time = current_time_ist)
      t = time.in_time_zone("Asia/Kolkata")
      case t.wday
      when 1, 2, 5 # Monday, Tuesday, Friday
        "NIFTY 50"
      when 3, 4    # Wednesday, Thursday
        "SENSEX"
      else
        "NIFTY 50" # Weekend default
      end
    end

    def allowed_to_trade_index?(underlying_symbol, time = current_time_ist)
      raw = underlying_symbol.to_s.upcase
      return false if raw.include?("BANKNIFTY")

      norm = if raw.include?("SENSEX")
               "SENSEX"
             elsif raw.include?("NIFTY")
               "NIFTY 50"
             else
               return false
             end

      norm == scheduled_index_for_day(time)
    end

    def schedule_description(time = current_time_ist)
      today_idx = scheduled_index_for_day(time)
      day_name = time.in_time_zone("Asia/Kolkata").strftime("%A")
      "Strict Schedule: Mon, Tue, Fri ➔ NIFTY 50 | Wed, Thu ➔ SENSEX (Today: #{day_name} ➔ #{today_idx})"
    end

    def off_day_rejection_reason(underlying_symbol, time = current_time_ist)
      expected = scheduled_index_for_day(time)
      day_name = time.in_time_zone("Asia/Kolkata").strftime("%A")
      "Schedule Restriction: Today is #{day_name} — trade ONLY #{expected} (Mon/Tue/Fri: NIFTY 50 only | Wed/Thu: SENSEX only). #{underlying_symbol} trading is disabled today."
    end

    # General check: checks if market is open for trading
    def in_trading_window?(time = current_time_ist, underlying: nil)
      in_indices_trading_window?(time)
    end

    # Returns active market segment: :indices or :closed
    def active_market_segment(time = current_time_ist)
      if in_indices_trading_window?(time)
        :indices
      else
        :closed
      end
    end

    # Human-readable current session description
    def current_session_name(time = current_time_ist)
      return "Market Closed (Weekend)" if weekend?(time)

      t = time.in_time_zone("Asia/Kolkata")
      minute = (t.hour * 60) + t.min

      if minute < 570
        "Pre-Market (Algo Window Opens at 9:30 AM IST)"
      elsif minute >= 570 && minute <= 915
        "Indices Live Scalper Window (9:30 AM - 3:15 PM IST • Unlimited Trades)"
      else
        "Session Closed (Closed at 3:15 PM IST • All Positions Auto Squared-Off)"
      end
    end

    def window_summary
      "Trading Hours: 9:30 AM - 3:15 PM IST (Mon - Fri • Auto Square-Off at 3:15 PM • Unlimited Trades)"
    end
  end
end

