# frozen_string_literal: true

class TradingHoursService
  # Indices (NIFTY 50, SENSEX) Continuous Day Session (Mon-Fri)
  # Trading open continuously 09:15 AM - 03:30 PM IST (Max 5 Trades/Day)
  INDICES_MARKET_OPEN_HOUR  = 9
  INDICES_MARKET_OPEN_MIN   = 15
  INDICES_MARKET_CLOSE_HOUR = 15
  INDICES_MARKET_CLOSE_MIN  = 30

  # Scalper Rules
  TARGET_POINTS    = 10.0
  SL_POINTS        = 5.0
  MAX_DAILY_TRADES = 5
  MIN_OPTION_PREMIUM_FOR_SL = 25.0 # Minimum option premium to prevent 5-point SL conflict

  class << self
    def current_time_ist
      Time.current.in_time_zone("Asia/Kolkata")
    end

    def weekend?(time = current_time_ist)
      t = time.in_time_zone("Asia/Kolkata")
      t.saturday? || t.sunday?
    end

    # Checks if current time is within Nifty, Sensex, Bank Nifty continuous trading window:
    # 09:15 AM - 03:30 PM IST (Mon-Fri)
    def in_indices_trading_window?(time = current_time_ist)
      return false if weekend?(time)

      t = time.in_time_zone("Asia/Kolkata")
      minute = (t.hour * 60) + t.min

      open_min  = (INDICES_MARKET_OPEN_HOUR * 60) + INDICES_MARKET_OPEN_MIN    # 555 (09:15)
      close_min = (INDICES_MARKET_CLOSE_HOUR * 60) + INDICES_MARKET_CLOSE_MIN # 930 (15:30)

      minute >= open_min && minute <= close_min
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

      if minute < 555
        "Pre-Market (Opens at 9:15 AM IST)"
      elsif minute >= 555 && minute <= 930
        "Indices Live Trading (9:15 AM - 3:30 PM IST | Max 5 Trades/Day)"
      else
        "Market Closed (Next Session: 9:15 AM IST)"
      end
    end

    def window_summary
      "Trading Hours: 9:15 AM - 3:30 PM IST (Mon - Fri | Max 5 Trades/Day)"
    end
  end
end

