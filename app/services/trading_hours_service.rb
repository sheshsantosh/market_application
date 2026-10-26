# frozen_string_literal: true

class TradingHoursService
  # Indices (NIFTY 50, SENSEX, BANKNIFTY) Sessions (Mon-Fri)
  # Session 1 (Morning): 09:30 AM - 11:30 AM IST
  INDICES_MORNING_START_HOUR = 9
  INDICES_MORNING_START_MIN  = 30
  INDICES_MORNING_END_HOUR   = 11
  INDICES_MORNING_END_MIN    = 30

  # Session 2 (Afternoon): 01:00 PM - 03:30 PM IST (13:00 - 15:30)
  INDICES_AFTERNOON_START_HOUR = 13
  INDICES_AFTERNOON_START_MIN  = 0
  INDICES_AFTERNOON_END_HOUR   = 15
  INDICES_AFTERNOON_END_MIN    = 30

  # Gold MCX Commodity Evening Session (Mon-Fri)
  # Evening: 06:00 PM - 10:00 PM IST (18:00 - 22:00)
  GOLD_START_HOUR = 18
  GOLD_START_MIN  = 0
  GOLD_END_HOUR   = 22
  GOLD_END_MIN    = 0

  # Scalper Rules
  TARGET_POINTS = 10.0
  SL_POINTS     = 5.0
  MIN_OPTION_PREMIUM_FOR_SL = 25.0 # Minimum option premium to prevent 5-point SL conflict

  class << self
    def current_time_ist
      Time.current.in_time_zone("Asia/Kolkata")
    end

    def weekend?(time = current_time_ist)
      t = time.in_time_zone("Asia/Kolkata")
      t.saturday? || t.sunday?
    end

    # Checks if current time is within Nifty, Sensex, Bank Nifty trading windows:
    # 09:30 AM - 11:30 AM IST or 01:00 PM - 03:30 PM IST (Mon-Fri)
    def in_indices_trading_window?(time = current_time_ist)
      return false if weekend?(time)

      t = time.in_time_zone("Asia/Kolkata")
      minute = (t.hour * 60) + t.min

      morning_start   = (INDICES_MORNING_START_HOUR * 60) + INDICES_MORNING_START_MIN       # 570 (09:30)
      morning_end     = (INDICES_MORNING_END_HOUR * 60) + INDICES_MORNING_END_MIN           # 690 (11:30)
      afternoon_start = (INDICES_AFTERNOON_START_HOUR * 60) + INDICES_AFTERNOON_START_MIN   # 780 (13:00)
      afternoon_end   = (INDICES_AFTERNOON_END_HOUR * 60) + INDICES_AFTERNOON_END_MIN       # 930 (15:30)

      (minute >= morning_start && minute <= morning_end) ||
        (minute >= afternoon_start && minute <= afternoon_end)
    end

    # Checks if current time is within Gold MCX trading window:
    # 06:00 PM - 10:00 PM IST (18:00 - 22:00 Mon-Fri)
    def in_gold_trading_window?(time = current_time_ist)
      return false if weekend?(time)

      t = time.in_time_zone("Asia/Kolkata")
      minute = (t.hour * 60) + t.min

      gold_start = (GOLD_START_HOUR * 60) + GOLD_START_MIN  # 1080 (18:00)
      gold_end   = (GOLD_END_HOUR * 60) + GOLD_END_MIN      # 1320 (22:00)

      minute >= gold_start && minute <= gold_end
    end

    # Alias for MCX window
    def in_mcx_trading_window?(time = current_time_ist)
      in_gold_trading_window?(time)
    end

    # General check:
    # If underlying given: checks specific market window.
    # Otherwise: returns true if either indices or gold window is open.
    def in_trading_window?(time = current_time_ist, underlying: nil)
      if underlying.present?
        sym = underlying.to_s.upcase
        if sym.include?("GOLD") || sym.include?("MCX") || sym.include?("SILVER") || sym.include?("CRUDE")
          return in_gold_trading_window?(time)
        else
          return in_indices_trading_window?(time)
        end
      end

      in_indices_trading_window?(time) || in_gold_trading_window?(time)
    end

    # Returns active market segment: :indices, :gold, or :closed
    def active_market_segment(time = current_time_ist)
      if in_indices_trading_window?(time)
        :indices
      elsif in_gold_trading_window?(time)
        :gold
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
        "Pre-Market (Next: Indices 9:30 AM)"
      elsif minute >= 570 && minute <= 690
        "Indices Morning Session (9:30 AM - 11:30 AM IST)"
      elsif minute > 690 && minute < 780
        "Mid-Day Pause (Next: Indices 1:00 PM)"
      elsif minute >= 780 && minute <= 930
        "Indices Afternoon Session (1:00 PM - 3:30 PM IST)"
      elsif minute > 930 && minute < 1080
        "Post-Market Pause (Next: Gold MCX 6:00 PM)"
      elsif minute >= 1080 && minute <= 1320
        "Gold MCX Evening Session (6:00 PM - 10:00 PM IST)"
      else
        "Night Pause (Next: Indices 9:30 AM)"
      end
    end

    def current_mcx_session_name(time = current_time_ist)
      if in_gold_trading_window?(time)
        "Gold MCX Evening Live (6:00 PM - 10:00 PM IST)"
      elsif weekend?(time)
        "MCX Closed (Weekend)"
      else
        "Gold MCX Opens at 6:00 PM IST"
      end
    end

    def window_summary
      "Indices: 9:30 AM - 11:30 AM & 1:00 PM - 3:30 PM | Gold MCX: 6:00 PM - 10:00 PM IST"
    end
  end
end
