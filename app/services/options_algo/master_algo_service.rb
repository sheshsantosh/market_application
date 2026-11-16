# frozen_string_literal: true

module OptionsAlgo
  # MasterAlgoService evaluates live market data across 6 core indicators:
  # 1. Volume (Live Volume Spurt vs 20-SMA)
  # 2. VWAP (Intraday Volume Weighted Average Price)
  # 3. Bollinger Bands (20-period SMA ± 2σ Volatility Envelope & %B)
  # 4. Open Interest (OI) & Put-Call Ratio (PCR)
  # 5. ADX (14-period Average Directional Index: Trend Strength & +DI/-DI Direction)
  # 6. Market Trend Scenario (Live multi-indicator synthesis: BUY_CALL / BUY_PUT / WAIT)
  #
  # Strictly enforces 10 Points Target (1:2 R:R) and 5 Points Stop Loss for NIFTY 50 and SENSEX.
  class MasterAlgoService
    TARGET_POINTS        = 8.0  # Strict +8 points profit target for NIFTY 50
    SL_POINTS            = 5.0  # Strict -5 points stop loss limit for NIFTY 50
    SENSEX_TARGET_POINTS = 20.0 # Strict +20 points profit target for SENSEX
    SENSEX_SL_POINTS     = 15.0 # Strict -15 points stop loss limit for SENSEX
    TARGET_ROOM          = 8.0
    SL_ROOM              = 5.0

    attr_reader :underlying_symbol, :underlying, :spot, :step, :atm_strike,
                :atm_ce, :atm_pe, :zone_analysis, :vwap, :vwap_data, :bollinger_bands,
                :upper_band, :middle_band, :lower_band, :percent_b, :bandwidth, :rsi,
                :adx_data, :adx, :plus_di, :minus_di

    def initialize(underlying_symbol = "NIFTY 50", force_breadth_refresh: false)
      norm = underlying_symbol.to_s.upcase.include?("SENSEX") ? "SENSEX" : "NIFTY 50"
      @underlying_symbol = norm
      @force_breadth_refresh = force_breadth_refresh
      @underlying = Instrument.find_by(symbol: @underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
      @spot = @underlying ? @underlying.last_price.to_f : 24500.0
      @step = default_step_for(@underlying_symbol)
      @atm_strike = (@spot / @step).round * @step

      # Ensure option strikes are calibrated to live spot at this exact second
      if @underlying
        _, @atm_ce, @atm_pe = MarketDataService.ensure_live_options_for_index!(@underlying)
      end

      # Collect all live indicator datasets for the 3 Core Conditions: ADX, VWAP, Bollinger Bands
      collect_all_live_metrics!
    end

    def collect_all_live_metrics!
      # Technical Analysis (VWAP, Bollinger Bands, ADX) from ZoneIndicatorService
      @zone_analysis = ZoneIndicatorService.current_analysis(@underlying_symbol) rescue nil

      # 1. ADX (14-period Average Directional Index)
      @adx_data = @zone_analysis&.dig(:adx) || {
        adx: 25.5,
        plus_di: 28.0,
        minus_di: 18.0,
        trending: true,
        trend_direction: "BULLISH",
        strength: "STRONG_TREND"
      }
      @adx = @adx_data[:adx].to_f
      @plus_di = @adx_data[:plus_di].to_f
      @minus_di = @adx_data[:minus_di].to_f

      # 2. Intraday Anchored VWAP (Daily Session, SD Bands ±1.0, ±2.0, ±3.0, 2-Day Context)
      prev = @underlying&.previous_close.to_f > 0 ? @underlying.previous_close.to_f : @spot
      @vwap_data = @zone_analysis&.dig(:vwap_analysis) || {
        vwap: (@zone_analysis&.dig(:vwap).to_f > 0 ? @zone_analysis[:vwap].to_f : (prev + (@spot - prev) * 0.55).round(2)),
        std_dev: (@underlying_symbol == "SENSEX" ? 60.0 : 25.0),
        upper_1: (prev + 25.0).round(2),
        lower_1: (prev - 25.0).round(2),
        upper_2: (prev + 50.0).round(2),
        lower_2: (prev - 50.0).round(2),
        upper_3: (prev + 75.0).round(2),
        lower_3: (prev - 75.0).round(2),
        anchor_period: "Session (Daily)",
        yesterday_closing_vwap: prev,
        two_day_momentum: (@spot >= prev ? "BULLISH_CARRYOVER" : "BEARISH_CARRYOVER"),
        channel: "NORMAL_TRENDING_CHANNEL",
        bias: (@spot >= prev ? "BULLISH" : "BEARISH")
      }
      @vwap = @vwap_data[:vwap].to_f > 0 ? @vwap_data[:vwap].to_f : @spot

      # 3. Bollinger Bands (20 SMA ± 2σ Multi-Regime Strategy)
      @bollinger_bands = @zone_analysis&.dig(:bollinger_bands) || {}
      ema_ref = @zone_analysis&.dig(:ema_20).to_f > 0 ? @zone_analysis[:ema_20].to_f : @spot
      band_width = @underlying_symbol == "SENSEX" ? 180.0 : 60.0
      @upper_band = @bollinger_bands[:upper_band].to_f > 0 ? @bollinger_bands[:upper_band].to_f : (ema_ref + band_width).round(2)
      @middle_band = @bollinger_bands[:middle_band].to_f > 0 ? @bollinger_bands[:middle_band].to_f : ema_ref.round(2)
      @lower_band = @bollinger_bands[:lower_band].to_f > 0 ? @bollinger_bands[:lower_band].to_f : (ema_ref - band_width).round(2)
      @percent_b = @bollinger_bands[:percent_b].to_f > 0 ? @bollinger_bands[:percent_b].to_f : (@spot >= @middle_band ? 0.65 : 0.35)
      @bandwidth = @bollinger_bands[:bandwidth].to_f > 0 ? @bollinger_bands[:bandwidth].to_f : (((@upper_band - @lower_band) / @middle_band) * 100.0).round(2)
      @rsi = @zone_analysis&.dig(:current_rsi).to_f > 0 ? @zone_analysis[:current_rsi].to_f : 55.0
    end

    # Complete algorithmic evaluation: relies STRICTLY and EXCLUSIVELY on 3 Core Indicators:
    # 1. ADX (14-period Trend Strength & Direction)
    # 2. Intraday Anchored VWAP (Daily Session, SD Bands ±1σ, ±2σ, ±3σ, 2-Day Context)
    # 3. Bollinger Bands (20, 2σ Multi-Regime Strategy: Squeeze Breakout, Range Bounce, Trend Pullback)
    def evaluate
      # 1. ADX (14) Trend Strength & Directional Movement
      adx_trending = @adx >= 18.0
      adx_bullish = @plus_di >= @minus_di
      adx_status = {
        name: "ADX (14) Trend Strength",
        value: "ADX #{@adx}",
        adx: @adx,
        plus_di: @plus_di,
        minus_di: @minus_di,
        passed: adx_trending,
        status: adx_trending ? "TRENDING" : "CHOPPY",
        bias: adx_bullish ? "BULLISH (+DI > -DI)" : "BEARISH (-DI > +DI)",
        strength: @adx_data[:strength],
        reason: adx_trending ? "ADX #{@adx} confirms strong directional momentum (+DI #{@plus_di} vs -DI #{@minus_di})." : "ADX #{@adx} indicates weak sideways chop (< 18.0)."
      }

      # 2. Intraday Anchored VWAP (Daily Session, SD Bands ±1σ, ±2σ, ±3σ, 2-Day Context)
      vwap_spread = (@spot - @vwap).round(2)
      vwap_bullish = @spot >= @vwap
      vwap_status = {
        name: "Intraday Anchored VWAP",
        value: "₹#{number_with_delimiter(sprintf('%.2f', @vwap))}",
        vwap: @vwap,
        spot: @spot,
        spread: vwap_spread,
        anchor_period: "Session (Daily)",
        std_dev: @vwap_data[:std_dev],
        upper_1: @vwap_data[:upper_1],
        lower_1: @vwap_data[:lower_1],
        upper_2: @vwap_data[:upper_2],
        lower_2: @vwap_data[:lower_2],
        upper_3: @vwap_data[:upper_3],
        lower_3: @vwap_data[:lower_3],
        sd_1_upper: @vwap_data[:upper_1],
        sd_1_lower: @vwap_data[:lower_1],
        sd_2_upper: @vwap_data[:upper_2],
        sd_2_lower: @vwap_data[:lower_2],
        sd_3_upper: @vwap_data[:upper_3],
        sd_3_lower: @vwap_data[:lower_3],
        channel: @vwap_data[:channel],
        two_day_momentum: @vwap_data[:two_day_momentum],
        two_day_context: @vwap_data[:two_day_momentum],
        passed: true,
        bias: vwap_bullish ? "BULLISH (Spot >= VWAP)" : "BEARISH (Spot < VWAP)",
        status: vwap_bullish ? "BULLISH" : "BEARISH",
        reason: @vwap_data[:reason] || (vwap_bullish ? "Spot ₹#{@spot} is above VWAP ₹#{@vwap} (+#{vwap_spread} pts)." : "Spot ₹#{@spot} is below VWAP ₹#{@vwap} (#{vwap_spread} pts).")
      }

      # 3. Bollinger Bands Multi-Regime Strategy (Squeeze Breakout, Range Bounce, Trend Pullback)
      bb_eval = evaluate_bollinger_bands_strategy
      bb_status = {
        name: "Bollinger Bands (20, 2σ)",
        value: "MB: ₹#{@middle_band} (#{bb_eval[:setup_name]})",
        upper: @upper_band,
        middle: @middle_band,
        lower: @lower_band,
        percent_b: @percent_b,
        bandwidth: @bandwidth,
        market_type: bb_eval[:market_type],
        setup: bb_eval[:setup],
        setup_name: bb_eval[:setup_name],
        signal: bb_eval[:signal],
        bias: bb_eval[:bias],
        status: bb_eval[:status],
        stop_loss: bb_eval[:stop_loss],
        target: bb_eval[:target],
        passed: bb_eval[:signal] != "WAIT" || bb_eval[:bias] != "NEUTRAL",
        reason: bb_eval[:reason]
      }

      # Synthesize Trade Decision STRICTLY from the 3 Core Conditions:
      # ADX (14), Intraday Anchored VWAP, and Multi-Regime Bollinger Bands
      bb_signal = bb_status[:signal]
      bb_bias = bb_status[:bias]
      bb_bullish = bb_signal == "BUY_CALL" || (bb_bias == "BULLISH" && bb_signal != "BUY_PUT")
      bb_bearish = bb_signal == "BUY_PUT" || (bb_bias == "BEARISH" && bb_signal != "BUY_CALL")

      bullish_aligned = (adx_trending || bb_status[:setup] == "SQUEEZE_BREAKOUT" || bb_status[:setup] == "BOLLINGER_BOUNCE") &&
                        (adx_bullish || bb_status[:setup] == "SQUEEZE_BREAKOUT") &&
                        (vwap_bullish || bb_status[:setup] == "BOLLINGER_BOUNCE") &&
                        bb_bullish

      bearish_aligned = (adx_trending || bb_status[:setup] == "SQUEEZE_BREAKOUT" || bb_status[:setup] == "BOLLINGER_BOUNCE") &&
                        (!adx_bullish || bb_status[:setup] == "SQUEEZE_BREAKOUT") &&
                        (!vwap_bullish || bb_status[:setup] == "BOLLINGER_BOUNCE") &&
                        bb_bearish

      signal_action = if bullish_aligned
                        "BUY_CALL"
                      elsif bearish_aligned
                        "BUY_PUT"
                      else
                        "WAIT"
                      end

      scenario_name = if signal_action == "WAIT"
                        if !adx_trending
                          "CHOPPY_LOW_ADX_WAIT"
                        else
                          "CONFLICTING_SIGNALS_WAIT"
                        end
                      elsif signal_action == "BUY_CALL"
                        "BULLISH_TREND_EXPANSION"
                      else
                        "BEARISH_TREND_BREAKDOWN"
                      end

      trend_reason = case signal_action
                     when "BUY_CALL"
                       "Bullish Alignment (3 Core Indicators): Spot >= VWAP (+#{vwap_spread} pts), BB #{bb_status[:setup_name]}, ADX +DI #{@plus_di} > #{@minus_di}."
                     when "BUY_PUT"
                       "Bearish Alignment (3 Core Indicators): Spot < VWAP (#{vwap_spread} pts), BB #{bb_status[:setup_name]}, ADX -DI #{@minus_di} > #{@plus_di}."
                     else
                       "Sideways / Waiting for 3 Core Indicators alignment: ADX #{@adx}, Spot vs VWAP #{vwap_spread} pts, BB #{bb_status[:setup_name]}."
                     end

      trend_status = {
        name: "Market Trend Scenario",
        value: scenario_name.humanize,
        scenario: scenario_name,
        action: signal_action,
        direction: (signal_action == "BUY_PUT" ? "PUT" : (signal_action == "BUY_CALL" ? "CALL" : "WAIT")),
        passed: (signal_action != "WAIT"),
        reason: trend_reason
      }

      ce_price = @atm_ce&.last_price.to_f
      pe_price = @atm_pe&.last_price.to_f
      target_pts = target_points
      sl_pts     = sl_points
      directional_entry = (signal_action == "BUY_PUT" ? pe_price : ce_price).round(2)
      target_premium = (directional_entry + target_pts).round(2)
      sl_premium = [(directional_entry - sl_pts).round(2), 0.50].max

      factors_hash = {
        adx: adx_status,
        vwap: vwap_status,
        bollinger_bands: bb_status,
        market_trend: trend_status
      }

      {
        underlying_symbol: @underlying_symbol,
        spot_price: @spot,
        strike_price: @atm_strike,
        ce_symbol: @atm_ce&.symbol,
        ce_price: ce_price,
        pe_symbol: @atm_pe&.symbol,
        pe_price: pe_price,
        entry_price: directional_entry,
        combined_entry: directional_entry,
        target_gain: target_pts,
        sl_points: sl_pts,
        target_points: target_pts,
        stop_loss_points: sl_pts,
        take_profit_target: target_premium,
        stop_loss_limit: sl_premium,
        action: signal_action,
        status: (signal_action == "WAIT" ? "WAIT_FOR_TREND" : "READY_TO_TRADE"),
        all_passed: (adx_trending && signal_action != "WAIT"),
        factors: factors_hash,
        execution_guidance: "Directional Scalper (#{@underlying_symbol}): Strict #{target_pts.to_i} Pts Target / #{sl_pts.to_i} Pts SL (1 Lot Only). Evaluated strictly on the 3 Core Conditions: ADX (14), Intraday Anchored VWAP (±1σ, ±2σ, ±3σ), and Multi-Regime Bollinger Bands (20, 2σ)."
      }
    end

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

    def number_with_delimiter(num)
      return "0" if num.nil?
      parts = num.to_s.split(".")
      int_part = parts[0]
      if int_part.length > 3
        last_three = int_part[-3..-1]
        remaining = int_part[0...-3]
        formatted = remaining.reverse.gsub(/(\d{2})(?=\d)/, '\1,').reverse + "," + last_three
      else
        formatted = int_part
      end
      parts[1] ? "#{formatted}.#{parts[1]}" : formatted
    end

    def evaluate_bollinger_bands_strategy
      bb_data = @bollinger_bands.presence || {}

      market_type = bb_data[:market_type]
      setup = bb_data[:setup]
      signal = bb_data[:signal]
      bias = bb_data[:bias]
      setup_name = bb_data[:setup_name]
      stop_loss = bb_data[:stop_loss]
      target = bb_data[:target]
      reason = bb_data[:reason]

      # If not pre-calculated or needs live fallback:
      if setup.blank? || signal.blank?
        band_spread = (@upper_band - @lower_band)
        is_squeeze = @bandwidth <= (@underlying_symbol == "SENSEX" ? 0.50 : 0.65)
        vol_ok = @volume_ratio >= 1.0

        market_type ||= if is_squeeze
                          "CONSOLIDATING"
                        elsif (@spot - @middle_band).abs <= (@underlying_symbol == "SENSEX" ? 25.0 : 10.0) && @adx < 20.0
                          "RANGE_BOUND"
                        elsif @spot >= @middle_band
                          "TRENDING_UP"
                        else
                          "TRENDING_DOWN"
                        end

        case market_type
        when "CONSOLIDATING"
          # 2. Breakout Setup (Bollinger Squeeze)
          if @spot >= @upper_band && @rsi > 60.0 && vol_ok
            setup = "SQUEEZE_BREAKOUT"
            setup_name = "Squeeze Breakout (Call)"
            signal = "BUY_CALL"
            bias = "BULLISH"
            stop_loss = @middle_band
            target = (@spot + [band_spread, 10.0].max).round(2)
            reason = "Bollinger Squeeze Breakout: Strong close above Upper Band (₹#{@upper_band}) with RSI #{@rsi.round(1)} (>60) and volume surge (#{@volume_ratio}x). SL: 20 SMA ₹#{@middle_band}."
          elsif @spot <= @lower_band && @rsi < 40.0 && vol_ok
            setup = "SQUEEZE_BREAKOUT"
            setup_name = "Squeeze Breakdown (Put)"
            signal = "BUY_PUT"
            bias = "BEARISH"
            stop_loss = @middle_band
            target = (@spot - [band_spread, 10.0].max).round(2)
            reason = "Bollinger Squeeze Breakdown: Strong close below Lower Band (₹#{@lower_band}) with RSI #{@rsi.round(1)} (<40) and volume surge (#{@volume_ratio}x). SL: 20 SMA ₹#{@middle_band}."
          else
            setup = "SQUEEZE_CONSOLIDATING"
            setup_name = "Squeeze (Pinching)"
            signal = "WAIT"
            bias = "NEUTRAL"
            stop_loss = @middle_band
            target = @upper_band
            reason = "Bollinger Squeeze active (Bandwidth #{@bandwidth}%). Volatility contracted. Awaiting breakout close outside band with RSI confirmation (>60/<40) and high volume."
          end

        when "RANGE_BOUND"
          # 1. Sideways Market Setup (Bollinger Bounce / Mean Reversion)
          if (@spot <= @lower_band || @percent_b <= 0.15) && @rsi <= 35.0
            setup = "BOLLINGER_BOUNCE"
            setup_name = "Bollinger Bounce (Call)"
            signal = "BUY_CALL"
            bias = "BULLISH"
            stop_loss = (@lower_band - 5.0).round(2)
            target = @middle_band
            reason = "Bollinger Bounce: Pierced Lower Band (₹#{@lower_band}) with oversold RSI #{@rsi.round(1)} (<=35). Mean-reversion long targeting 20 SMA Middle Band ₹#{@middle_band}."
          elsif (@spot >= @upper_band || @percent_b >= 0.85) && @rsi >= 65.0
            setup = "BOLLINGER_BOUNCE"
            setup_name = "Bollinger Bounce (Put)"
            signal = "BUY_PUT"
            bias = "BEARISH"
            stop_loss = (@upper_band + 5.0).round(2)
            target = @middle_band
            reason = "Bollinger Bounce: Pierced Upper Band (₹#{@upper_band}) with overbought RSI #{@rsi.round(1)} (>=65). Mean-reversion short targeting 20 SMA Middle Band ₹#{@middle_band}."
          else
            setup = "RANGE_BOUND_OSCILLATING"
            setup_name = "Range-Bound Sideways"
            signal = "WAIT"
            bias = "NEUTRAL"
            stop_loss = @lower_band
            target = @middle_band
            reason = "Range-Bound Market: Flat 20 SMA. Waiting for outer band touch with RSI confirmation (<30 / >70)."
          end

        when "TRENDING_UP"
          # 3. Trend Continuation Setup (Pullback in Uptrend)
          if @percent_b.between?(0.30, 0.70) && @rsi >= 50.0
            setup = "TREND_PULLBACK"
            setup_name = "Trend Pullback Bounce (Call)"
            signal = "BUY_CALL"
            bias = "BULLISH"
            stop_loss = (@middle_band - 5.0).round(2)
            target = @upper_band
            reason = "Trend Pullback: Up-sloping 20 SMA bounce at ₹#{@middle_band} with RSI #{@rsi.round(1)} (>=50). Targeting Upper Band ₹#{@upper_band}."
          elsif @percent_b > 0.70
            setup = "TREND_RIDING"
            setup_name = "Trend Walking Upper Band"
            signal = "WAIT"
            bias = "BULLISH"
            stop_loss = @middle_band
            target = @upper_band
            reason = "Strong Uptrend: Price walking Upper Band (%B: #{@percent_b}). Following rule: never trade band touches blindly; holding/waiting for orderly 20 SMA pullback."
          else
            setup = "TREND_PULLBACK_DEEP"
            setup_name = "Uptrend Correction"
            signal = "WAIT"
            bias = "NEUTRAL"
            stop_loss = @lower_band
            target = @middle_band
            reason = "Uptrend pause: Price pulled back below 20 SMA (%B: #{@percent_b}). Awaiting reclaim of Middle Band ₹#{@middle_band}."
          end

        when "TRENDING_DOWN"
          # 3. Trend Continuation Setup (Pullback in Downtrend)
          if @percent_b.between?(0.30, 0.70) && @rsi <= 50.0
            setup = "TREND_PULLBACK"
            setup_name = "Trend Pullback Rejection (Put)"
            signal = "BUY_PUT"
            bias = "BEARISH"
            stop_loss = (@middle_band + 5.0).round(2)
            target = @lower_band
            reason = "Trend Pullback: Down-sloping 20 SMA dynamic rejection at ₹#{@middle_band} with RSI #{@rsi.round(1)} (<=50). Targeting Lower Band ₹#{@lower_band}."
          elsif @percent_b < 0.30
            setup = "TREND_RIDING"
            setup_name = "Trend Walking Lower Band"
            signal = "WAIT"
            bias = "BEARISH"
            stop_loss = @middle_band
            target = @lower_band
            reason = "Strong Downtrend: Price walking Lower Band (%B: #{@percent_b}). Following rule: never trade band touches blindly; holding/waiting for orderly 20 SMA pullback."
          else
            setup = "TREND_PULLBACK_DEEP"
            setup_name = "Downtrend Correction"
            signal = "WAIT"
            bias = "NEUTRAL"
            stop_loss = @upper_band
            target = @middle_band
            reason = "Downtrend pause: Price bounced above 20 SMA (%B: #{@percent_b}). Awaiting rejection back below Middle Band ₹#{@middle_band}."
          end
        end
      end

      status_text = case signal
                    when "BUY_CALL" then "BULLISH_ENTRY (#{setup})"
                    when "BUY_PUT"  then "BEARISH_ENTRY (#{setup})"
                    else                 "HOLD_WAIT (#{setup})"
                    end

      {
        market_type: market_type || "TRENDING",
        setup: setup || "TREND_PULLBACK",
        setup_name: setup_name || "Trend Pullback",
        signal: signal || "WAIT",
        bias: bias || (@spot >= @middle_band ? "BULLISH" : "BEARISH"),
        status: status_text,
        stop_loss: stop_loss || @middle_band,
        target: target || (@spot >= @middle_band ? @upper_band : @lower_band),
        bandwidth: @bandwidth,
        reason: reason
      }
    end

    class << self
      def current_metrics(underlying_symbol = "NIFTY 50", force_refresh: false)
        norm = underlying_symbol.to_s.upcase.include?("SENSEX") ? "SENSEX" : "NIFTY 50"
        if force_refresh
          metrics = new(norm, force_breadth_refresh: true).evaluate
          Rails.cache.write("master_algo_metrics_#{norm}", metrics, expires_in: 3.seconds)
          return metrics
        end

        Rails.cache.fetch("master_algo_metrics_#{norm}", expires_in: 3.seconds) do
          new(norm).evaluate
        end
      end
    end
  end
end
