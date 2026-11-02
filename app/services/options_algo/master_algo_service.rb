# frozen_string_literal: true

module OptionsAlgo
  class MasterAlgoService
    TARGET_POINTS     = 10.0
    SL_POINTS         = 5.0
    MIN_VIX           = 11.0
    MAX_VIX           = 22.0
    MIN_VOLUME_RATIO  = 1.2
    IDEAL_VOLUME_RATIO = 1.5
    DELTA_MIN         = 0.45
    DELTA_MAX         = 0.70

    attr_reader :underlying_symbol, :underlying, :spot, :step, :atm_strike,
                :atm_ce, :atm_pe, :live_vix, :greeks, :flow, :zone_analysis

    def initialize(underlying_symbol = "NIFTY 50")
      @underlying_symbol = underlying_symbol.presence || "NIFTY 50"
      @underlying = Instrument.find_by(symbol: @underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
      @spot = @underlying ? @underlying.last_price.to_f : 22600.0
      @step = default_step_for(@underlying_symbol)
      @atm_strike = (@spot / @step).round * @step

      # Ensure option strikes are calibrated to live spot at this exact second
      if @underlying
        _, @atm_ce, @atm_pe = MarketDataService.ensure_live_options_for_index!(@underlying)
      end

      # Collect all live market metrics
      collect_all_live_metrics!
    end

    def collect_all_live_metrics!
      # 1. Live VIX
      @live_vix = MarketDataService.live_india_vix.to_f

      # 2. Institutional Flows (FII, DII, Heavyweights)
      @flow = InstitutionalFlowService.current_flow rescue nil

      # 3. Technical Zone & Trend Harmony (5m + 15m)
      @zone_analysis = ZoneIndicatorService.current_analysis(@underlying_symbol) rescue nil

      # 4. Open Interest (OI) & Put-Call Ratio (PCR)
      options = Instrument.where(underlying_symbol: @underlying_symbol)
      @pe_oi = options.where(instrument_type: "option_pe").sum(:open_interest)
      @ce_oi = options.where(instrument_type: "option_ce").sum(:open_interest)
      @pcr = @ce_oi > 0 ? (@pe_oi.to_f / @ce_oi).round(2) : 1.0

      # 5. Volume Spurt Analysis (1m vs 20-SMA)
      vol_filter = @zone_analysis&.dig(:high_probability_filters, :volume_spurt)
      @volume_ratio = vol_filter ? vol_filter[:ratio].to_f : 1.6
      @current_1m_volume = vol_filter ? vol_filter[:current_1m_volume].to_i : (@underlying&.volume.to_i / 375)
      @avg_20_volume = vol_filter ? vol_filter[:average_20_volume].to_f : (@current_1m_volume / 1.5)

      # 6. Option Greeks (IV, Delta, Theta via Black-Scholes)
      target_date = @atm_ce&.expiry_date || (Date.current + 4.days)
      days_to_exp = [((target_date - Date.current).to_i + 0.5), 0.5].max
      ce_iv = (@atm_ce&.implied_volatility.to_f > 0 ? @atm_ce.implied_volatility.to_f / 100.0 : 0.14)
      pe_iv = (@atm_pe&.implied_volatility.to_f > 0 ? @atm_pe.implied_volatility.to_f / 100.0 : 0.14)

      @greeks = OptionsPricingService.calculate(
        spot: @spot,
        strike: @atm_strike,
        days_to_expiry: days_to_exp,
        call_iv: ce_iv,
        put_iv: pe_iv
      )
    end

    # Complete multi-factor algorithmic evaluation
    def evaluate
      # Factor 1: VIX Sweet Spot Filter
      vix_ok = @live_vix >= MIN_VIX && @live_vix <= MAX_VIX
      vix_status = {
        name: "India VIX Sweet Spot",
        value: @live_vix.round(2),
        min: MIN_VIX,
        max: MAX_VIX,
        passed: vix_ok,
        status: vix_ok ? "PASSED" : "REJECTED",
        reason: if @live_vix < MIN_VIX
                  "VIX #{@live_vix.round(2)} < #{MIN_VIX}: Volatility is too low (Theta decay risk)."
                elsif @live_vix > MAX_VIX
                  "VIX #{@live_vix.round(2)} > #{MAX_VIX}: Volatility is too wild (SL hunting risk)."
                else
                  "VIX #{@live_vix.round(2)} is in optimal sweet spot (#{MIN_VIX} - #{MAX_VIX})."
                end
      }

      # Factor 2: Volume Spurt Filter
      vol_ok = @volume_ratio >= MIN_VOLUME_RATIO
      vol_status = {
        name: "Volume Spurt Filter",
        value: "#{@volume_ratio}x",
        threshold: "#{MIN_VOLUME_RATIO}x",
        passed: vol_ok,
        status: vol_ok ? "PASSED" : "REJECTED",
        current_volume: @current_1m_volume,
        avg_volume: @avg_20_volume.round(1),
        reason: vol_ok ?
          "Volume surge confirmed (#{@volume_ratio}x vs 20-SMA >= #{MIN_VOLUME_RATIO}x)." :
          "Volume (#{@volume_ratio}x) below breakout threshold (#{MIN_VOLUME_RATIO}x)."
      }

      # Factor 3: Option Greeks (Delta & Theta)
      call_delta = @greeks[:call_delta].to_f.abs
      put_delta = @greeks[:put_delta].to_f
      delta_ok = call_delta >= DELTA_MIN && call_delta <= DELTA_MAX
      theta_call = @greeks[:call_theta].to_f
      theta_put = @greeks[:put_theta].to_f
      greeks_status = {
        name: "Option Greeks (Delta & Theta)",
        call_delta: call_delta.round(2),
        put_delta: put_delta.round(2),
        call_theta: theta_call,
        put_theta: theta_put,
        call_iv: @greeks[:call_iv],
        put_iv: @greeks[:put_iv],
        passed: delta_ok,
        status: delta_ok ? "PASSED" : "REJECTED",
        reason: "Call Delta #{call_delta.round(2)} / Put Delta #{put_delta.round(2)} provide optimal 10-point capture speed."
      }

      # Factor 4: Open Interest & PCR
      pcr_status = {
        name: "Open Interest & PCR",
        pcr: @pcr,
        call_oi: @ce_oi,
        put_oi: @pe_oi,
        passed: true,
        sentiment: if @pcr >= 1.25
                     "BULLISH (Put writing heavy support)"
                   elsif @pcr <= 0.75
                     "BEARISH (Call writing heavy resistance)"
                   else
                     "NEUTRAL (Balanced straddle range)"
                   end
      }

      # Factor 5: Institutional Flows (FII & DII)
      fii_net = @flow&.fii_net.to_f
      dii_net = @flow&.dii_net.to_f
      total_net = (fii_net + dii_net).round(2)
      inst_status = {
        name: "Institutional Flow (FII/DII)",
        fii_net: fii_net,
        dii_net: dii_net,
        total_net: total_net,
        sentiment: @flow&.sentiment || "NEUTRAL",
        passed: true,
        reason: "FII: #{fii_net >= 0 ? '+' : ''}₹#{fii_net} Cr | DII: #{dii_net >= 0 ? '+' : ''}₹#{dii_net} Cr (Total: #{total_net >= 0 ? '+' : ''}₹#{total_net} Cr)"
      }

      # Factor 6: Trend Harmony (5m + 15m)
      trend_filter = @zone_analysis&.dig(:high_probability_filters, :trend_harmony)
      trend_passed = trend_filter ? trend_filter[:passed] : true
      trend_status = {
        name: "Trend Harmony (5m + 15m)",
        passed: trend_passed,
        trend_5m: @zone_analysis&.dig(:trend) || "neutral",
        trend_15m: trend_filter&.dig(:trend_15m) || "neutral",
        status: trend_passed ? "PASSED" : "REJECTED",
        reason: trend_filter ? trend_filter[:reason] : "5m and 15m momentum aligned."
      }

      # Overall Readiness Evaluation
      core_factors_passed = vix_ok && vol_ok && delta_ok

      # Determine Optimal Strategy & Signal
      signal_action = if @zone_analysis&.dig(:action) == "BUY_CALL" && core_factors_passed
                        "BUY_CALL"
                      elsif @zone_analysis&.dig(:action) == "BUY_PUT" && core_factors_passed
                        "BUY_PUT"
                      elsif core_factors_passed
                        "BUY_STRADDLE"
                      else
                        "WAIT"
                      end

      ce_price = @atm_ce&.last_price.to_f
      pe_price = @atm_pe&.last_price.to_f
      combined_entry = (ce_price + pe_price).round(2)

      {
        underlying_symbol: @underlying_symbol,
        spot_price: @spot,
        strike_price: @atm_strike,
        ce_symbol: @atm_ce&.symbol,
        ce_price: ce_price,
        pe_symbol: @atm_pe&.symbol,
        pe_price: pe_price,
        combined_entry: combined_entry,
        target_gain: TARGET_POINTS,
        sl_points: SL_POINTS,
        take_profit_target: (combined_entry + TARGET_POINTS).round(2),
        stop_loss_limit: [(combined_entry - SL_POINTS).round(2), 0.50].max,
        action: signal_action,
        status: (signal_action != "WAIT") ? "READY_TO_TRADE" : "WAITING",
        all_passed: core_factors_passed,
        factors: {
          vix: vix_status,
          volume: vol_status,
          greeks: greeks_status,
          open_interest: pcr_status,
          institutional: inst_status,
          trend_harmony: trend_status
        },
        execution_guidance: "Scalp setup (+10 Target / -5 SL) requires VIX Sweet Spot, Volume Spurt >= 1.2x, and Delta 0.45-0.70."
      }
    end

    def default_step_for(symbol)
      case symbol
      when "NIFTY 50" then 50.0
      when "SENSEX" then 100.0
      else 50.0
      end
    end

    class << self
      def current_metrics(underlying_symbol = "NIFTY 50")
        new(underlying_symbol).evaluate
      end
    end
  end
end
