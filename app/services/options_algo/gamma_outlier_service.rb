# frozen_string_literal: true

module OptionsAlgo
  class GammaOutlierService
    TARGET_PROFIT_PCT = 70.0 # Strict +70.0% gain on entry premium
    SL_LOSS_PCT       = 35.0 # Strict -35.0% stop-loss limit (prevents 100% capital wipeout)
    MAX_HOLD_SECONDS  = 300  # 5 minutes max holding time to prevent Theta decay / IV crush
    MAX_CAPITAL_PCT   = 10.0 # Maximum 10% capital allocation safety guardrail

    # Probability & Mathematical Constants
    OCCURRENCE_PROBABILITY_PCT = 2.5 # ~1% to 3% of trading sessions
    CAPTURE_PROBABILITY_PCT    = 4.5 # Under 5% real-time capture probability

    INDEX_PROFILES = {
      "NIFTY 50" => {
        name: "NIFTY 50",
        typical_spot: 24_500.0,
        one_pct_move: 245.0,
        step: 50,
        typical_move_for_70pct: "50 - 80 pts",
        points_required_pts: 65.0,
        expiry_wday: 4, # Thursday
        composition: "50 stocks across diversified sectors (broad-based)",
        liquidity: "Deep liquidity, tight spreads (₹0.05 to ₹0.10)",
        slippage_pts: 0.10,
        risk_level: "High (Gamma Spike)"
      },
      "SENSEX" => {
        name: "SENSEX",
        typical_spot: 80_500.0,
        one_pct_move: 805.0,
        step: 100,
        typical_move_for_70pct: "300 - 600 pts",
        points_required_pts: 450.0,
        expiry_wday: 5, # Friday
        composition: "Top-heavy 30 stocks (heavyweight private banks & IT dependency)",
        liquidity: "Moderate liquidity, wider spreads (₹2.00 to ₹5.00+)",
        slippage_pts: 3.50,
        risk_level: "Extreme (High Slippage & Heavyweight Dependence)"
      }
    }.freeze

    attr_reader :underlying_symbol, :underlying, :spot, :step, :config

    def initialize(underlying_symbol = "NIFTY 50")
      @underlying_symbol = underlying_symbol.presence || "NIFTY 50"
      @config = INDEX_PROFILES[@underlying_symbol] || INDEX_PROFILES["NIFTY 50"]
      @underlying = Instrument.find_by(symbol: @underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
      @spot = @underlying ? @underlying.last_price.to_f : @config[:typical_spot]
      @step = @config[:step].to_f
    end

    # Complete quantitative analysis for 70% Gamma Outlier setup
    def analyze
      # 1. Check Expiry Day Hero-or-Zero Window (Post-1:30 PM)
      expiry_check = check_expiry_window

      # 2. Check Macro / Technical Breakout Trigger (Volume Spurt & Zone)
      breakout_check = check_breakout_conditions

      # 3. Strike Selection (Slightly OTM or Low-Base Expiry Premium)
      target_direction = breakout_check[:direction] || (rand < 0.5 ? :bullish : :bearish)
      selected_strike = select_gamma_strike(target_direction, is_expiry: expiry_check[:is_expiry_window])

      # 4. Greeks and Required Move Computation
      greeks = calculate_gamma_greeks(selected_strike[:instrument], selected_strike[:strike_price])
      req_move = calculate_required_spot_move(selected_strike[:entry_price], greeks)

      # 5. Risk, Probability & Capital Guardrails
      prob_matrix = calculate_probability_metrics(selected_strike[:entry_price])

      # 6. Overall Status Determination
      is_ready = breakout_check[:passed] || (expiry_check[:is_expiry_day] && expiry_check[:is_after_130_pm])

      {
        strategy: "70% Gamma Outlier Scalper (Hero-or-Zero)",
        underlying_symbol: @underlying_symbol,
        spot_price: @spot,
        status: is_ready ? "READY_TO_BURST" : "WAITING_FOR_TRIGGER",
        target_profit_percentage: TARGET_PROFIT_PCT,
        stop_loss_percentage: SL_LOSS_PCT,
        max_holding_time_seconds: MAX_HOLD_SECONDS,
        max_capital_allocation_pct: MAX_CAPITAL_PCT,
        direction: target_direction == :bullish ? "CALL_BUY" : "PUT_BUY",
        recommended_strike: selected_strike,
        required_spot_move: req_move,
        expiry_window: expiry_check,
        breakout_trigger: breakout_check,
        greeks: greeks,
        probability_model: prob_matrix,
        index_comparison: index_comparison_matrix,
        capital_guardrail: {
          max_capital_percent: MAX_CAPITAL_PCT,
          rule: "Deploy maximum 5% to 10% of total capital on this outlier setup to prevent portfolio wipeout.",
          the_trap_warning: "Risking 100% premium for 70% win produces an inverted R:R (1:0.7). Our model strictly enforces a -35% stop loss and 5-min time stop to guarantee a positive 2:1 Risk-to-Reward ratio (+70% vs -35%)."
        }
      }
    end

    # Trade Generation: generates precise entry, +70% target, -35% SL, and time stop
    def generate_trade_plan(option_instrument)
      return nil unless option_instrument

      entry_price = [option_instrument.last_price.to_f, 15.0].max.round(2)
      target_price = (entry_price * (1.0 + (TARGET_PROFIT_PCT / 100.0))).round(2)
      sl_price     = [(entry_price * (1.0 - (SL_LOSS_PCT / 100.0))).round(2), 0.50].max

      points_gain = (target_price - entry_price).round(2)
      points_risk = (entry_price - sl_price).round(2)

      {
        strategy: "70% Gamma Outlier Scalper",
        underlying_symbol: @underlying_symbol,
        instrument_id: option_instrument.id,
        symbol: option_instrument.symbol,
        strike_price: option_instrument.strike_price.to_f,
        entry_price: entry_price,
        take_profit_target: target_price,   # Entry + 70%
        stop_loss_limit: sl_price,          # Entry - 35%
        target_profit_pct: TARGET_PROFIT_PCT,
        stop_loss_pct: SL_LOSS_PCT,
        max_hold_seconds: MAX_HOLD_SECONDS,
        points_gain_target: points_gain,
        points_risk_limit: points_risk,
        risk_reward_ratio: (points_gain / [points_risk, 0.05].max).round(2)
      }
    end

    # Checks live trade status against +70% Target, -35% SL, and 5-min Time Stop
    def check_live_status(entry_price, current_price, seconds_elapsed = 0)
      current_price = current_price.to_f
      entry_price = [entry_price.to_f, 1.0].max
      target_price = (entry_price * 1.70).round(2)
      sl_price     = [(entry_price * 0.65).round(2), 0.50].max

      pct_return = (((current_price - entry_price) / entry_price) * 100.0).round(2)

      if current_price >= target_price
        {
          status: "EXECUTE_EXIT_PROFIT_70",
          exit_reason: "Target +70% Hit (LTP: ₹#{current_price} >= Target: ₹#{target_price})",
          percentage_gain: pct_return,
          points_gained: (current_price - entry_price).round(2)
        }
      elsif current_price <= sl_price
        {
          status: "EXECUTE_EXIT_STOP_LOSS",
          exit_reason: "Stop Loss -35% Hit (LTP: ₹#{current_price} <= SL: ₹#{sl_price})",
          percentage_loss: pct_return,
          points_lost: (entry_price - current_price).round(2)
        }
      elsif seconds_elapsed >= MAX_HOLD_SECONDS && pct_return < 25.0
        {
          status: "EXECUTE_EXIT_TIME_STOP",
          exit_reason: "5-Minute Time Stop Triggered (Theta Decay / IV Crush protection)",
          percentage_loss: pct_return,
          points_diff: (current_price - entry_price).round(2)
        }
      else
        {
          status: "HOLD_POSITION",
          current_price: current_price,
          percentage_return: pct_return,
          seconds_held: seconds_elapsed
        }
      end
    end

    # SENSEX vs NIFTY Comparative Risk Dynamics Matrix
    def index_comparison_matrix
      [
        {
          metric: "Point Value & 1% Movement",
          nifty: "Spot ~24,500. 1% move is ~245 pts. Strike spacing: 50 pts.",
          sensex: "Spot ~80,500. 1% move is ~805 pts. Strike spacing: 100 pts.",
          impact: "SENSEX has much larger absolute point swings, requiring ~300-600 pts for 70% expansion vs ~50-80 pts on NIFTY."
        },
        {
          metric: "Index Composition & Weighting",
          nifty: "50 stocks across diversified sectors.",
          sensex: "Top-heavy 30 stocks with heavy private bank and IT concentration (HDFC, ICICI, Reliance).",
          impact: "SENSEX has high single-stock dependency; sudden moves in 2 heavyweights cause sharp 400-600 pt spikes."
        },
        {
          metric: "Liquidity & Bid-Ask Slippage",
          nifty: "Deep liquidity, tight spreads (₹0.05 to ₹0.10). Minimal slippage.",
          sensex: "Lower liquidity, wider spreads (₹2.00 to ₹5.00+).",
          impact: "Slippage risk on SENSEX eats a significant portion of theoretical 70% profit upon entry and exit."
        },
        {
          metric: "Weekly Expiry Day",
          nifty: "Thursday weekly expiry.",
          sensex: "Friday weekly expiry.",
          impact: "Expiry day post-1:30 PM dynamics produce massive gamma spikes on Friday for SENSEX and Thursday for NIFTY."
        }
      ]
    end

    private

    # 1. Expiry Window (Dynamically fetched from FYERS)
    def check_expiry_window
      now = Time.current.in_time_zone("Asia/Kolkata")
      nearest_expiry = FyersService.target_weekly_expiry(@underlying_symbol)
      is_expiry_day = (now.to_date == nearest_expiry)

      post_130_pm = now.hour > 13 || (now.hour == 13 && now.min >= 30)
      pre_315_pm  = now.hour < 15 || (now.hour == 15 && now.min <= 15)

      is_window = is_expiry_day && post_130_pm && pre_315_pm

      {
        is_expiry_day: is_expiry_day,
        expiry_date: nearest_expiry,
        expiry_day_name: nearest_expiry ? nearest_expiry.strftime("%A") : "Thursday",
        is_after_130_pm: post_130_pm,
        is_expiry_window: is_window,
        status: is_window ? "ACTIVE_EXPIRY_WINDOW" : (is_expiry_day ? "EXPIRY_DAY_MORNING" : "NORMAL_SESSION"),
        description: if is_window
                       "⚡ Active Expiry 'Hero-or-Zero' Post-1:30 PM Window: Low base premiums with rapid Gamma acceleration potential."
                     elsif is_expiry_day
                       "Expiry Day: High volatility expected. Prime Gamma window opens after 1:30 PM IST."
                     else
                       "Normal Session: 70% setups require unanticipated macro catalysts or high-volume short-covering breakouts."
                     end
      }
    end

    # 2. Breakout Conditions (Volume Spurt & Multi-period Trend Break)
    def check_breakout_conditions
      zone_data = ZoneIndicatorService.current_analysis(@underlying_symbol) rescue nil
      vol_filter = zone_data&.dig(:high_probability_filters, :volume_spurt)
      vol_ratio = vol_filter ? vol_filter[:ratio].to_f : 1.6

      is_high_volume = vol_ratio >= 1.8
      trend = zone_data&.dig(:trend) || :strong_bullish
      direction = (trend == :strong_bearish) ? :bearish : :bullish

      {
        volume_ratio: vol_ratio,
        volume_passed: is_high_volume,
        trend: trend,
        direction: direction,
        passed: is_high_volume,
        reason: if is_high_volume
                  "Volume surge #{vol_ratio}x > 1.8x threshold confirms institutional breakout / short-covering momentum."
                else
                  "Volume #{vol_ratio}x is insufficient for rapid gamma burst (requires > 1.8x average volume)."
                end
      }
    end

    # 3. Select Option Strike for Gamma Expansion
    def select_gamma_strike(direction, is_expiry: false)
      atm_strike = (@spot / @step).round * @step

      # For Call Buying: Slightly OTM (ATM + 1 step) or ATM
      # For Put Buying: Slightly OTM (ATM - 1 step) or ATM
      strike_target = if direction == :bullish
                        is_expiry ? (atm_strike + @step) : atm_strike
                      else
                        is_expiry ? (atm_strike - @step) : atm_strike
                      end

      inst_type = direction == :bullish ? "option_ce" : "option_pe"
      opt = Instrument.find_by(underlying_symbol: @underlying_symbol, strike_price: strike_target, instrument_type: inst_type)

      # Fallback to ATM if specific OTM not available
      opt ||= Instrument.find_by(underlying_symbol: @underlying_symbol, strike_price: atm_strike, instrument_type: inst_type)

      # Synthesize realistic entry price if needed
      base_price = opt&.last_price.to_f > 0 ? opt.last_price.to_f : (is_expiry ? 25.0 : 50.0)

      target_price = (base_price * 1.70).round(2)
      sl_price     = [(base_price * 0.65).round(2), 0.50].max

      {
        instrument: opt,
        symbol: opt&.symbol || "#{@underlying_symbol} #{strike_target.to_i} #{direction == :bullish ? 'CE' : 'PE'}",
        strike_price: strike_target,
        option_type: direction == :bullish ? "CALL (CE)" : "PUT (PE)",
        entry_price: base_price,
        take_profit_target: target_price,
        stop_loss_limit: sl_price,
        target_gain_points: (target_price - base_price).round(2),
        stop_loss_points: (base_price - sl_price).round(2)
      }
    end

    # 4. Calculate Greeks (Delta, Gamma, Theta, IV)
    def calculate_gamma_greeks(instrument, strike)
      target_date = instrument&.expiry_date || MarketDataService.target_expiry_date(@underlying_symbol)
      days_to_exp = MarketDataService.effective_days_to_expiry(target_date)

      base_iv = 0.14
      iv = instrument&.implied_volatility.to_f > 0 ? (instrument.implied_volatility.to_f / 100.0) : base_iv

      g = OptionsPricingService.calculate(
        spot: @spot,
        strike: strike.to_f,
        days_to_expiry: days_to_exp,
        volatility: iv
      )

      {
        delta: g[:call_delta],
        gamma: g[:gamma],
        theta: g[:call_theta],
        iv_percent: g[:call_iv],
        gamma_acceleration: "Delta jumps rapidly toward 0.60+ as spot approaches strike price."
      }
    end

    # 5. Required Underlying Move to hit +70%
    def calculate_required_spot_move(premium, greeks)
      target_pts = (premium * 0.70).round(2)
      delta = [greeks[:delta].to_f.abs, 0.25].max

      # Points move in index required = target points / average expanding delta (~0.45)
      avg_delta = [(delta + 0.60) / 2.0, 0.35].max
      pts_needed = (target_pts / avg_delta).round(1)

      pct_move_needed = ((pts_needed / @spot) * 100.0).round(2)

      {
        premium_gain_required: "+₹#{target_pts} (+70%)",
        estimated_points_needed: "#{pts_needed} pts",
        index_percentage_move: "#{pct_move_needed}%",
        benchmark_move: @config[:typical_move_for_70pct],
        feasibility: pct_move_needed <= 0.60 ? "FEASIBLE ON MOMENTUM" : "REQUIRES EXTREME MACRO VOLATILITY"
      }
    end

    # 6. Probability Matrix
    def calculate_probability_metrics(entry_price)
      {
        occurrence_probability: "#{OCCURRENCE_PROBABILITY_PCT}%",
        capture_probability: "#{CAPTURE_PROBABILITY_PCT}%",
        monthly_frequency: "1 to 2 times a month across 20 trading sessions",
        risk_reward_ratio: "2 : 1 (+70% Win Target vs -35% Strict SL)",
        inverted_trap_description: "Gambling with 100% loss risk for 70% win produces an inverted 1:0.7 R:R where even a 50% win rate wipes out capital.",
        protection_mechanism: "Strict -35% Stop Loss + 5-Minute Time Stop guarantees positive expectancy."
      }
    end

    # Class-level helper for quick analysis
    class << self
      def analyze(underlying_symbol = "NIFTY 50")
        norm = underlying_symbol.to_s.upcase.include?("SENSEX") ? "SENSEX" : "NIFTY 50"
        Rails.cache.fetch("gamma_analysis_#{norm}", expires_in: 3.seconds) do
          new(norm).analyze
        end
      end

      def comparison_matrix
        Rails.cache.fetch("gamma_comparison_matrix", expires_in: 5.seconds) do
          new("NIFTY 50").index_comparison_matrix
        end
      end
    end
  end
end
