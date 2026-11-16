# frozen_string_literal: true

module OptionsAlgo
  class StrongZoneScalperService
    TARGET_POINTS        = 10.0
    SL_POINTS            = 5.0
    SENSEX_TARGET_POINTS = 20.0
    SENSEX_SL_POINTS     = 15.0

    attr_reader :spot, :trend, :vix, :step, :underlying_symbol

    def initialize(spot_price, trend_strength: nil, current_vix: 14.5, underlying_symbol: "NIFTY 50", step: nil)
      @spot = spot_price.to_f
      @trend = trend_strength&.to_sym
      @vix = current_vix.to_f
      @underlying_symbol = underlying_symbol || "NIFTY 50"
      @step = (step.to_f > 0 ? step.to_f : default_step_for(@underlying_symbol))
    end

    def analyze_and_strike
      # If trend is not provided, detect it via ZoneIndicatorService
      if @trend.nil?
        analysis = ZoneIndicatorService.current_analysis(@underlying_symbol)
        @trend = analysis ? analysis[:trend] : :sideways
        @vix = analysis&.dig(:high_probability_filters, :vix_sweet_spot, :current_vix) || @vix
      end

      # 3 High-Probability Filters: Volatility (VIX) Sweet Spot (11.0 <= VIX <= 22.0)
      if @vix < 11.0
        return { action: "NO_TRADE", reason: "Market volatility is dead (India VIX #{@vix} < 11.0). High theta decay risk." }
      elsif @vix > 22.0
        return { action: "NO_TRADE", reason: "Market volatility is too wild (India VIX #{@vix} > 22.0). #{sl_points.to_i}-point SL will get hunted in milliseconds." }
      end

      return { action: "NO_TRADE", reason: "Market is sideways or in choppy zone." } if @trend == :sideways
      return { action: "NO_TRADE", reason: "Price is overextended beyond 20 EMA pullback zone." } if @trend == :overextended

      # Dynamic Strike Selection based on index intervals (1-strike In-The-Money for Delta ~0.60)
      if @trend == :strong_bullish
        selected_strike = ((@spot - @step) / @step).round * @step
        {
          signal: "BUY_CALL",
          action: "BUY_CALL",
          recommended_strike: "#{selected_strike.to_i} CE",
          strike_price: selected_strike,
          option_type: "option_ce",
          delta_estimate: 0.60,
          entry_condition: "Trigger only on 20 EMA Pullback Confirmation",
          target_premium_gain: target_points,
          stop_loss_premium_drop: sl_points,
          max_holding_time_seconds: 300 # 5 Minutes Max
        }
      elsif @trend == :strong_bearish
        selected_strike = ((@spot + @step) / @step).round * @step
        {
          signal: "BUY_PUT",
          action: "BUY_PUT",
          recommended_strike: "#{selected_strike.to_i} PE",
          strike_price: selected_strike,
          option_type: "option_pe",
          delta_estimate: 0.60,
          entry_condition: "Trigger only on 20 EMA Rejection Confirmation",
          target_premium_gain: target_points,
          stop_loss_premium_drop: sl_points,
          max_holding_time_seconds: 300 # 5 Minutes Max
        }
      else
        { action: "NO_TRADE", reason: "No clear pullback setup detected." }
      end
    end

    private

    def target_points
      TradingHoursService.target_points_for(@underlying_symbol)
    end

    def sl_points
      TradingHoursService.sl_points_for(@underlying_symbol)
    end

    def default_step_for(symbol)
      case symbol
      when "NIFTY 50" then 50.0
      when "SENSEX" then 100.0
      else 50.0
      end
    end
  end
end

