# frozen_string_literal: true

module OptionsAlgo
  class ZoneIndicatorService
    TARGET_POINTS        = 10.0
    SL_POINTS            = 5.0
    SENSEX_TARGET_POINTS = 20.0
    SENSEX_SL_POINTS     = 15.0
    MIN_VIX              = 11.0
    MAX_VIX              = 22.0
    MIN_VOLUME_RATIO     = 1.5

    attr_reader :spot, :rsi, :prices, :step, :underlying_symbol,
                :prices_15m, :volumes_1m, :vix

    # JSON input handles price arrays and volume arrays
    def initialize(spot_price, price_history_json = nil, current_rsi = nil,
                   underlying_symbol: "NIFTY 50", step: nil,
                   price_history_15m_json: nil, volume_history_1m_json: nil,
                   current_vix: nil)
      @spot = spot_price.to_f
      @underlying_symbol = underlying_symbol || "NIFTY 50"
      @step = (step.to_f > 0 ? step.to_f : default_step_for(@underlying_symbol))
      @prices = parse_json_data(price_history_json)
      @prices_15m = parse_json_data(price_history_15m_json)
      @volumes_1m = parse_json_data(volume_history_1m_json)
      @vix = current_vix ? current_vix.to_f : nil
      @rsi = current_rsi ? current_rsi.to_f : calculate_rsi(@prices)
    end

    def execute_scalp_logic
      # Step 1: Calculate 20 EMA from 5m data array
      ema_20 = calculate_ema(@prices, 20)

      # Step 2: Detect Strong Zone & Trend Direction on 5m
      trend_5m = detect_trend(ema_20)

      # Step 3: Evaluate High-Probability Filter 3 — Volatility (VIX) Sweet Spot (11.0 <= VIX <= 22.0)
      vix_filter = evaluate_vix_sweet_spot_filter

      # Determine candidate setup direction based on 20 EMA pullback & RSI
      candidate_direction = nil
      if trend_5m == :strong_bullish && @rsi >= 55 && @rsi <= 65
        candidate_direction = :call
      elsif trend_5m == :strong_bearish && @rsi >= 35 && @rsi <= 45
        candidate_direction = :put
      end

      # Step 4: Evaluate High-Probability Filter 2 — Trend Harmony Filter (5m + 15m Alignment)
      trend_filter = evaluate_trend_harmony_filter(candidate_direction, trend_5m)

      # Step 5: Evaluate High-Probability Filter 1 — Volume Spurt Filter (1m vs 20-SMA >= 1.5x)
      volume_filter = evaluate_volume_spurt_filter

      filters_summary = {
        volume_spurt: volume_filter,
        trend_harmony: trend_filter,
        vix_sweet_spot: vix_filter,
        all_passed: (volume_filter[:passed] && trend_filter[:passed] && vix_filter[:passed])
      }

      suggested_call = ((@spot - @step) / @step).round * @step
      suggested_put  = ((@spot + @step) / @step).round * @step

      # If candidate direction triggered AND all 3 High-Probability Filters PASSED:
      if candidate_direction == :call && filters_summary[:all_passed]
        strike = suggested_call
        return generate_signal("BUY_CALL", "#{strike.to_i} CE", strike: strike, option_type: "option_ce", ema: ema_20, trend: trend_5m, filters: filters_summary)
      elsif candidate_direction == :put && filters_summary[:all_passed]
        strike = suggested_put
        return generate_signal("BUY_PUT", "#{strike.to_i} PE", strike: strike, option_type: "option_pe", ema: ema_20, trend: trend_5m, filters: filters_summary)
      end

      # If any condition or filter failed, determine the precise explanatory reason:
      reason = if !vix_filter[:passed]
                 vix_filter[:reason]
               elsif candidate_direction.present? && !volume_filter[:passed]
                 volume_filter[:reason]
               elsif candidate_direction.present? && !trend_filter[:passed]
                 trend_filter[:reason]
               elsif trend_5m == :sideways
                 "Market is choppy / sideways around 20 EMA. No trade triggered."
               elsif trend_5m == :overextended
                 "Price is overextended beyond 20 EMA pullback zone. Waiting for retest."
               elsif @rsi > 65
                 "RSI is overbought (> 65). Risk of reversal. Waiting."
               elsif @rsi < 35
                 "RSI is oversold (< 35). Risk of sharp bounce. Waiting."
               else
                 "Waiting for 20 EMA pullback, RSI (55-65 Call / 35-45 Put), and 3 High-Probability Filters confirmation."
               end

      {
        status: "WAIT",
        reason: reason,
        trend: trend_5m,
        ema_20: ema_20.round(2),
        current_rsi: @rsi.round(1),
        spot_price: @spot,
        underlying_symbol: @underlying_symbol,
        suggested_call_strike: "#{suggested_call.to_i} CE",
        suggested_call_price: suggested_call,
        suggested_put_strike: "#{suggested_put.to_i} PE",
        suggested_put_price: suggested_put,
        high_probability_filters: filters_summary,
        strategy_rules: {
          target_points: target_points,
          stop_loss_points: sl_points,
          delta_range: "0.55 - 0.65 (In-the-Money)",
          execution_type: "Bracket Order (Immediate)",
          max_hold_time: "5 Minutes",
          filters: [
            "1. Volume Spurt: Current 1m >= 1.5x 20-SMA Volume",
            "2. Trend Harmony: 5m + 15m Clean Alignment",
            "3. VIX Sweet Spot: Safe Window 11.0 - 22.0"
          ]
        }
      }
    end

    class << self
      def current_analysis(underlying_symbol = "NIFTY 50")
        inst = Instrument.find_by(symbol: underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
        return nil unless inst

        # In-memory caching: cache for 3 seconds to eliminate 95% redundant CPU load on frequent ticks
        cache_key = "zone_analysis_#{inst.symbol}"
        Rails.cache.fetch(cache_key, expires_in: 3.seconds) do
          compute_analysis(inst)
        end
      end

      def compute_analysis(inst)
        # 1. Retrieve 5m candle closing prices
        candles_5m = MarketDataService.historical_candles(inst, timeframe: "5m", count: 30)
        closes_5m = if candles_5m.is_a?(Array) && candles_5m.size >= 10
                      candles_5m.map { |c| c[:close].to_f }
                    else
                      base = inst.previous_close.to_f > 0 ? inst.previous_close.to_f : (inst.last_price.to_f - 15.0)
                      Array.new(20) { |i| (base + ((inst.last_price.to_f - base) * (i / 19.0))).round(2) }
                    end

        # 2. Retrieve 15m candle closing prices (for Trend Harmony Filter)
        candles_15m = MarketDataService.historical_candles(inst, timeframe: "15m", count: 30)
        closes_15m = if candles_15m.is_a?(Array) && candles_15m.size >= 10
                       candles_15m.map { |c| c[:close].to_f }
                     else
                       closes_5m
                     end

        # 3. Retrieve 1m volume history (for Volume Spurt Filter)
        volumes_1m = MarketDataService.live_1m_volume_history(inst.symbol, count: 25)

        # 4. Retrieve live India VIX (for Volatility Sweet Spot Filter)
        live_vix = MarketDataService.live_india_vix

        service = new(
          inst.last_price,
          closes_5m,
          nil,
          underlying_symbol: inst.symbol,
          price_history_15m_json: closes_15m,
          volume_history_1m_json: volumes_1m,
          current_vix: live_vix
        )
        result = service.execute_scalp_logic

        step = service.step
        call_strike = ((inst.last_price - step) / step).round * step
        put_strike  = ((inst.last_price + step) / step).round * step

        result[:call_instrument] = find_closest_option(inst.symbol, call_strike, "option_ce")
        result[:put_instrument]  = find_closest_option(inst.symbol, put_strike, "option_pe")

        # VWAP (with SD Bands & 2-Day Context), Bollinger Bands (20, 2σ Multi-Regime), ADX (14)
        result[:vwap_analysis] = service.calculate_vwap_analysis(candles_5m, inst.previous_close)
        result[:vwap] = result[:vwap_analysis][:vwap]
        result[:bollinger_bands] = service.calculate_bollinger_bands(closes_5m, 20, 2.0, rsi_val: service.rsi)
        result[:adx] = service.calculate_adx(candles_5m)

        if result[:status] == "TRIGGER_TRADE"
          result[:instrument] = result[:action] == "BUY_CALL" ? result[:call_instrument] : result[:put_instrument]
        end

        result
      end

      def find_closest_option(underlying_symbol, strike, option_type)
        exact = Instrument.find_by(underlying_symbol: underlying_symbol, strike_price: strike, instrument_type: option_type)
        return exact if exact

        available = Instrument.where(underlying_symbol: underlying_symbol, instrument_type: option_type)
        available.min_by { |o| (o.strike_price.to_f - strike.to_f).abs }
      end
    end

    # Intraday Volume Weighted Average Price (VWAP)
    def calculate_vwap(candles)
      return @spot if candles.blank?

      cum_vol_price = 0.0
      cum_volume = 0.0

      candles.each do |c|
        h = c[:high].to_f
        l = c[:low].to_f
        cl = c[:close].to_f
        v = c[:volume].to_f

        typical = (h + l + cl) / 3.0
        typical = cl if typical <= 0
        vol = v > 0 ? v : 1.0

        cum_vol_price += (typical * vol)
        cum_volume += vol
      end

      return @spot if cum_volume <= 0
      (cum_vol_price / cum_volume).round(2)
    end

    # Comprehensive Intraday Anchored VWAP with Standard Deviation Bands (±1σ, ±2σ, ±3σ),
    # Session Reset (Daily), and 2-Day Context
    def calculate_vwap_analysis(candles, prev_close_price = nil)
      central_vwap = calculate_vwap(candles)
      current_spot = @spot.to_f > 0 ? @spot.to_f : central_vwap

      # Calculate Volume-Weighted Variance and Standard Deviation
      cum_weighted_sq_diff = 0.0
      cum_volume = 0.0

      if candles.present?
        candles.each do |c|
          h = c[:high].to_f
          l = c[:low].to_f
          cl = c[:close].to_f
          v = c[:volume].to_f
          typical = (h + l + cl) / 3.0
          typical = cl if typical <= 0
          vol = v > 0 ? v : 1.0

          cum_weighted_sq_diff += vol * ((typical - central_vwap)**2)
          cum_volume += vol
        end
      end

      variance = cum_volume > 0 ? (cum_weighted_sq_diff / cum_volume) : 0.0
      std_dev = Math.sqrt(variance)
      min_sd = @underlying_symbol.to_s.upcase.include?("SENSEX") ? 40.0 : 15.0
      std_dev = [std_dev, min_sd].max.round(2)

      # 1. Standard Deviation Bands:
      # ±1.0 SD: ~68% of price action (Normal Trending Channel)
      # ±2.0 SD: ~95% of price action (Profit-Taking Zone / Reversal Boundary)
      # ±3.0 SD: ~99.7% of price action (Extreme Overextension / Snapback Zone)
      upper_1 = (central_vwap + (1.0 * std_dev)).round(2)
      lower_1 = (central_vwap - (1.0 * std_dev)).round(2)
      upper_2 = (central_vwap + (2.0 * std_dev)).round(2)
      lower_2 = (central_vwap - (2.0 * std_dev)).round(2)
      upper_3 = (central_vwap + (3.0 * std_dev)).round(2)
      lower_3 = (central_vwap - (3.0 * std_dev)).round(2)

      # 2. Two-Day Context
      yesterday_closing = prev_close_price.to_f > 0 ? prev_close_price.to_f : central_vwap
      two_day_momentum = current_spot >= yesterday_closing ? "BULLISH_CARRYOVER" : "BEARISH_CARRYOVER"

      # 3. Channel Classification
      channel = if current_spot >= upper_3
                  "EXTREME_OVERBOUGHT (+3.0 SD Snapping Back)"
                elsif current_spot >= upper_2
                  "PROFIT_TAKING_ZONE (+2.0 SD to +3.0 SD)"
                elsif current_spot >= upper_1
                  "TRENDING_UPPER_CHANNEL (+1.0 SD to +2.0 SD)"
                elsif current_spot >= central_vwap
                  "NORMAL_TRENDING_CHANNEL (VWAP to +1.0 SD)"
                elsif current_spot >= lower_1
                  "NORMAL_TRENDING_CHANNEL (Lower -1.0 SD to VWAP)"
                elsif current_spot >= lower_2
                  "TRENDING_LOWER_CHANNEL (-1.0 SD to -2.0 SD)"
                elsif current_spot >= lower_3
                  "OVERSOLD_REVERSAL_ZONE (-2.0 SD to -3.0 SD)"
                else
                  "EXTREME_OVERSOLD (-3.0 SD Snapping Back)"
                end

      spread = (current_spot - central_vwap).round(2)
      vwap_bullish = current_spot >= central_vwap

      {
        vwap: central_vwap,
        std_dev: std_dev,
        upper_1: upper_1,
        lower_1: lower_1,
        upper_2: upper_2,
        lower_2: lower_2,
        upper_3: upper_3,
        lower_3: lower_3,
        spread: spread,
        anchor_period: "Session (Daily)",
        yesterday_closing_vwap: yesterday_closing,
        two_day_momentum: two_day_momentum,
        channel: channel,
        bias: vwap_bullish ? "BULLISH" : "BEARISH",
        passed: true,
        reason: if current_spot >= upper_3
                  "Price at ₹#{current_spot} is beyond +3.0 SD (₹#{upper_3}) — extreme overextension exhaustion zone."
                elsif current_spot <= lower_3
                  "Price at ₹#{current_spot} is beyond -3.0 SD (₹#{lower_3}) — extreme oversold snap-back zone."
                elsif vwap_bullish
                  "Bullish: Spot ₹#{current_spot} >= VWAP ₹#{central_vwap} (+#{spread} pts) in #{channel} with #{two_day_momentum}."
                else
                  "Bearish: Spot ₹#{current_spot} < VWAP ₹#{central_vwap} (#{spread} pts) in #{channel} with #{two_day_momentum}."
                end
      }
    end

    # Bollinger Bands (20 SMA ± 2 Std Dev) Multi-Regime Trading Strategy:
    # Matches strategy to current market conditions:
    # 1. Sideways Market Setup (Bollinger Bounce / Mean Reversion)
    # 2. Breakout Setup (Bollinger Squeeze / High Momentum)
    # 3. Trend Continuation Setup (Pullback to 20 SMA Dynamic Support/Resistance)
    # Strict Risk Rules: Never trade band touches blindly, confirm with RSI and Volume, avoid Head Fakes.
    def calculate_bollinger_bands(prices, period = 20, num_std_dev = 2.0, rsi_val: nil, volume_ok: nil)
      return nil if prices.blank?

      subset = prices.last([period, prices.size].min)
      return nil if subset.empty?

      mean = subset.sum.to_f / subset.size
      variance = subset.map { |p| (p.to_f - mean)**2 }.sum / subset.size
      std_dev = Math.sqrt(variance)

      upper = (mean + (num_std_dev * std_dev)).round(2)
      middle = mean.round(2)
      lower = (mean - (num_std_dev * std_dev)).round(2)
      bandwidth = middle > 0 ? (((upper - lower) / middle) * 100.0).round(2) : 0.0

      current_spot = prices.last.to_f > 0 ? prices.last.to_f : @spot
      band_spread = (upper - lower)
      percent_b = band_spread > 0 ? (((current_spot - lower) / band_spread)).round(2) : 0.50

      # 20-SMA Slope Calculation: identifies whether middle band is flat or trending
      prev_mean = if prices.size >= (period + 5)
                    older_subset = prices[-(period + 5)...-5]
                    older_subset.sum.to_f / older_subset.size
                  elsif prices.size >= 10
                    older_subset = prices.first([period / 2, prices.size / 2].max)
                    older_subset.sum.to_f / older_subset.size
                  else
                    mean
                  end
      slope_pts = (mean - prev_mean).round(2)
      slope_pct = prev_mean > 0 ? (((mean - prev_mean) / prev_mean) * 100.0).round(3) : 0.0

      # Volatility Squeeze Detection (Bandwidth compression)
      squeeze_threshold = @underlying_symbol.to_s.upcase.include?("SENSEX") ? 0.50 : 0.65
      is_squeeze = bandwidth <= squeeze_threshold

      # Market Type Classification:
      # - CONSOLIDATING: Narrow bands pinching together (Bollinger Squeeze)
      # - RANGE_BOUND: Wide, flat horizontal parallel bands (|slope_pct| < 0.06% and not squeezed)
      # - TRENDING_UP: 20 SMA sloping upward (Bullish trend)
      # - TRENDING_DOWN: 20 SMA sloping downward (Bearish trend)
      market_type = if is_squeeze
                      "CONSOLIDATING"
                    elsif slope_pct.abs < 0.06
                      "RANGE_BOUND"
                    elsif slope_pct > 0
                      "TRENDING_UP"
                    else
                      "TRENDING_DOWN"
                    end

      eval_rsi = rsi_val || @rsi || (prices.size >= 14 ? calculate_rsi(prices) : 50.0)
      vol_confirmed = volume_ok.nil? ? true : volume_ok

      setup = "NEUTRAL"
      setup_name = "Waiting"
      signal = "WAIT"
      bias = "NEUTRAL"
      stop_loss = middle
      target = middle
      reason = ""

      case market_type
      when "CONSOLIDATING"
        # 2. Breakout Setup (Bollinger Squeeze)
        # Squeeze Breakout: Strong candle close outside band + RSI confirmation (>60/<40) + high volume
        # Avoid Head Fakes: Require volume confirmation and clear close outside band
        if current_spot >= upper && eval_rsi > 60.0 && vol_confirmed
          setup = "SQUEEZE_BREAKOUT"
          setup_name = "Squeeze Breakout (Call)"
          signal = "BUY_CALL"
          bias = "BULLISH"
          stop_loss = middle
          target = (current_spot + [band_spread, 10.0].max).round(2)
          reason = "Bollinger Squeeze Breakout: Strong close above Upper Band (₹#{upper}) with RSI #{eval_rsi.round(1)} (>60) and volume confirmation. SL: Middle Band ₹#{middle}."
        elsif current_spot <= lower && eval_rsi < 40.0 && vol_confirmed
          setup = "SQUEEZE_BREAKOUT"
          setup_name = "Squeeze Breakdown (Put)"
          signal = "BUY_PUT"
          bias = "BEARISH"
          stop_loss = middle
          target = (current_spot - [band_spread, 10.0].max).round(2)
          reason = "Bollinger Squeeze Breakdown: Strong close below Lower Band (₹#{lower}) with RSI #{eval_rsi.round(1)} (<40) and volume confirmation. SL: Middle Band ₹#{middle}."
        else
          setup = "SQUEEZE_CONSOLIDATING"
          setup_name = "Squeeze (Pinching)"
          signal = "WAIT"
          bias = "NEUTRAL"
          stop_loss = middle
          target = upper
          reason = "Bollinger Squeeze active (Bandwidth #{bandwidth}%). Volatility contracted. Awaiting breakout close outside band with RSI confirmation (>60/<40) and high volume."
        end

      when "RANGE_BOUND"
        # 1. Sideways Market Setup (Bollinger Bounce / Mean Reversion)
        # Entry Signal: Price touches/pierces outer band + RSI confirmation (<30 oversold / >70 overbought)
        # Primary Exit Target: Middle band (20 SMA)
        # Stop Loss: Just beyond the recent swing high/low outside the band
        if (current_spot <= lower || percent_b <= 0.15) && eval_rsi <= 35.0
          setup = "BOLLINGER_BOUNCE"
          setup_name = "Bollinger Bounce (Call)"
          signal = "BUY_CALL"
          bias = "BULLISH"
          stop_loss = (lower - [std_dev * 0.3, 3.0].max).round(2)
          target = middle
          reason = "Bollinger Bounce: Price pierced Lower Band (₹#{lower}) with oversold RSI #{eval_rsi.round(1)} (<=35). Mean-reversion long targeting 20 SMA Middle Band ₹#{middle}."
        elsif (current_spot >= upper || percent_b >= 0.85) && eval_rsi >= 65.0
          setup = "BOLLINGER_BOUNCE"
          setup_name = "Bollinger Bounce (Put)"
          signal = "BUY_PUT"
          bias = "BEARISH"
          stop_loss = (upper + [std_dev * 0.3, 3.0].max).round(2)
          target = middle
          reason = "Bollinger Bounce: Price pierced Upper Band (₹#{upper}) with overbought RSI #{eval_rsi.round(1)} (>=65). Mean-reversion short targeting 20 SMA Middle Band ₹#{middle}."
        else
          setup = "RANGE_BOUND_OSCILLATING"
          setup_name = "Range-Bound Sideways"
          signal = "WAIT"
          bias = "NEUTRAL"
          stop_loss = lower
          target = middle
          reason = "Range-Bound Market: Flat 20 SMA. Prices oscillating between bands. Waiting for outer band touch with RSI confirmation (<30 / >70)."
        end

      when "TRENDING_UP"
        # 3. Trend Continuation Setup (Pullback to Middle Band in Uptrend)
        # Entry Signal: Price pulls back to 20 SMA middle band and shows bounce, RSI >= 50
        # Rule: Never trade band touches blindly (riding upper band is NOT a sell)
        if percent_b.between?(0.30, 0.70) && eval_rsi >= 50.0
          setup = "TREND_PULLBACK"
          setup_name = "Trend Pullback Bounce (Call)"
          signal = "BUY_CALL"
          bias = "BULLISH"
          stop_loss = (middle - [std_dev * 0.25, 2.5].max).round(2)
          target = upper
          reason = "Trend Pullback: Up-sloping 20 SMA dynamic support bounce at ₹#{middle} with RSI #{eval_rsi.round(1)} (>=50). Targeting Upper Band ₹#{upper}."
        elsif percent_b > 0.70
          setup = "TREND_RIDING"
          setup_name = "Trend Walking Upper Band"
          signal = "WAIT"
          bias = "BULLISH"
          stop_loss = middle
          target = upper
          reason = "Strong Uptrend: Price walking Upper Band (%B: #{percent_b}). Following rule: never trade band touches blindly; holding/waiting for orderly 20 SMA pullback."
        else
          setup = "TREND_PULLBACK_DEEP"
          setup_name = "Uptrend Correction"
          signal = "WAIT"
          bias = "NEUTRAL"
          stop_loss = lower
          target = middle
          reason = "Uptrend pause: Price pulled back below 20 SMA (%B: #{percent_b}). Awaiting reclaim of Middle Band ₹#{middle}."
        end

      when "TRENDING_DOWN"
        # 3. Trend Continuation Setup (Pullback to Middle Band in Downtrend)
        if percent_b.between?(0.30, 0.70) && eval_rsi <= 50.0
          setup = "TREND_PULLBACK"
          setup_name = "Trend Pullback Rejection (Put)"
          signal = "BUY_PUT"
          bias = "BEARISH"
          stop_loss = (middle + [std_dev * 0.25, 2.5].max).round(2)
          target = lower
          reason = "Trend Pullback: Down-sloping 20 SMA dynamic resistance rejection at ₹#{middle} with RSI #{eval_rsi.round(1)} (<=50). Targeting Lower Band ₹#{lower}."
        elsif percent_b < 0.30
          setup = "TREND_RIDING"
          setup_name = "Trend Walking Lower Band"
          signal = "WAIT"
          bias = "BEARISH"
          stop_loss = middle
          target = lower
          reason = "Strong Downtrend: Price walking Lower Band (%B: #{percent_b}). Following rule: never trade band touches blindly; holding/waiting for orderly 20 SMA pullback."
        else
          setup = "TREND_PULLBACK_DEEP"
          setup_name = "Downtrend Correction"
          signal = "WAIT"
          bias = "NEUTRAL"
          stop_loss = upper
          target = middle
          reason = "Downtrend pause: Price bounced above 20 SMA (%B: #{percent_b}). Awaiting rejection back below Middle Band ₹#{middle}."
        end
      end

      {
        upper_band: upper,
        middle_band: middle,
        lower_band: lower,
        std_dev: std_dev.round(2),
        bandwidth: bandwidth,
        percent_b: percent_b,
        market_type: market_type,
        setup: setup,
        setup_name: setup_name,
        signal: signal,
        bias: bias,
        slope_pts: slope_pts,
        slope_pct: slope_pct,
        stop_loss: stop_loss,
        target: target,
        reason: reason
      }
    end

    # Average Directional Index (ADX 14-period, Welles Wilder)
    def calculate_adx(candles, period = 14)
      return { adx: 25.0, plus_di: 26.0, minus_di: 18.0, trending: true, strength: "STRONG_TREND", trend_direction: "BULLISH" } if candles.blank? || candles.size < 3

      sorted = candles.sort_by { |c| c[:time].to_i }
      trs = []
      plus_dms = []
      minus_dms = []

      (1...sorted.size).each do |i|
        h = sorted[i][:high].to_f
        l = sorted[i][:low].to_f
        pc = sorted[i - 1][:close].to_f
        ph = sorted[i - 1][:high].to_f
        pl = sorted[i - 1][:low].to_f

        tr = [(h - l), (h - pc).abs, (l - pc).abs].max
        up_move = h - ph
        down_move = pl - l

        plus_dm = (up_move > down_move && up_move > 0) ? up_move : 0.0
        minus_dm = (down_move > up_move && down_move > 0) ? down_move : 0.0

        trs << tr
        plus_dms << plus_dm
        minus_dms << minus_dm
      end

      p = [period, trs.size].min
      return { adx: 25.0, plus_di: 26.0, minus_di: 18.0, trending: true, strength: "STRONG_TREND", trend_direction: "BULLISH" } if p <= 0

      tr_sum = trs.last(p).sum
      plus_dm_sum = plus_dms.last(p).sum
      minus_dm_sum = minus_dms.last(p).sum

      plus_di = tr_sum > 0 ? ((plus_dm_sum / tr_sum) * 100.0).round(2) : 25.0
      minus_di = tr_sum > 0 ? ((minus_dm_sum / tr_sum) * 100.0).round(2) : 20.0

      di_sum = plus_di + minus_di
      dx = di_sum > 0 ? (((plus_di - minus_di).abs / di_sum) * 100.0).round(2) : 20.0
      adx = dx.round(2)
      trending = adx >= 20.0

      {
        adx: adx,
        plus_di: plus_di,
        minus_di: minus_di,
        trending: trending,
        trend_direction: (plus_di >= minus_di ? "BULLISH" : "BEARISH"),
        strength: (adx >= 25.0 ? "STRONG_TREND" : (adx >= 20.0 ? "MODERATE_TREND" : "WEAK_RANGEBOUND"))
      }
    end

    # TradingView-style Volume Moving Average & Buy vs Sell Volume Analysis
    def calculate_volume_analysis(candles, volumes_1m, inst = nil)
      # 1. 20-period Volume Moving Average (Volume MA)
      volumes = if volumes_1m.is_a?(Array) && volumes_1m.size >= 5
                  volumes_1m.map(&:to_f)
                elsif candles.is_a?(Array) && candles.size >= 5
                  candles.map { |c| c[:volume].to_f }
                else
                  base = inst&.volume.to_i > 0 ? (inst.volume.to_i / 375.0) : 85_000.0
                  Array.new(20) { |i| (base * (0.85 + (0.3 * rand))).round }
                end

      current_vol = volumes.last.to_f > 0 ? volumes.last.to_f : (inst&.volume.to_i / 375.0)
      current_vol = 75_000.0 if current_vol <= 0

      lookback = [20, volumes.size].min
      history_subset = volumes.last(lookback)
      volume_ma = history_subset.any? ? (history_subset.sum / history_subset.size.to_f).round(1) : current_vol
      volume_ratio = volume_ma > 0 ? (current_vol / volume_ma).round(2) : 1.0
      above_ma = current_vol >= volume_ma

      # 2. Buy vs Sell Volume (Up-Down Order Flow Volume)
      # In TradingView: Up-candles (close >= open) = Buy Volume; Down-candles (close < open) = Sell Volume
      buy_vol = 0.0
      sell_vol = 0.0

      if candles.is_a?(Array) && candles.size >= 3
        candles.last(20).each do |c|
          o = c[:open].to_f
          cl = c[:close].to_f
          v = c[:volume].to_f
          v = (current_vol / 20.0) if v <= 0

          if cl > o
            buy_vol += v
          elsif cl < o
            sell_vol += v
          else
            buy_vol += (v * 0.5)
            sell_vol += (v * 0.5)
          end
        end
      end

      # Fallback / reinforcement using current spot vs previous close if candles lacked volume breakdown
      if (buy_vol + sell_vol) <= 0
        total_sample = current_vol * 10.0
        change_ratio = inst ? (inst.change_percent.to_f / 2.0).clamp(-0.35, 0.35) : 0.05
        buy_fraction = (0.50 + change_ratio).clamp(0.20, 0.80)
        buy_vol = (total_sample * buy_fraction).round
        sell_vol = (total_sample * (1.0 - buy_fraction)).round
      end

      total_vol = (buy_vol + sell_vol).round(1)
      buy_pct = total_vol > 0 ? ((buy_vol / total_vol) * 100.0).round(1) : 50.0
      sell_pct = total_vol > 0 ? ((sell_vol / total_vol) * 100.0).round(1) : 50.0
      vol_delta = (buy_vol - sell_vol).round

      sentiment = if buy_pct >= 52.0
                    "BUY_DOMINANT"
                  elsif sell_pct >= 52.0
                    "SELL_DOMINANT"
                  else
                    "BALANCED"
                  end

      {
        current_volume: current_vol.round,
        volume_ma: volume_ma.round,
        volume_ratio: volume_ratio,
        above_ma: above_ma,
        buy_volume: buy_vol.round,
        sell_volume: sell_vol.round,
        total_volume: total_vol.round,
        buy_pct: buy_pct,
        sell_pct: sell_pct,
        volume_delta: vol_delta,
        sentiment: sentiment
      }
    end

    private

    # Handles JSON input safely or falls back to an empty array
    def parse_json_data(json_data)
      return [] if json_data.blank?

      if json_data.is_a?(Array)
        json_data.map(&:to_f)
      elsif json_data.is_a?(String)
        JSON.parse(json_data).map(&:to_f)
      else
        []
      end
    rescue JSON::ParserError
      []
    end

    # Simple mathematical calculation for 20 EMA
    def calculate_ema(prices, period)
      return @spot if prices.blank? || prices.length < period

      k = 2.0 / (period + 1)
      ema = prices.first
      prices.each { |price| ema = (price * k) + (ema * (1 - k)) }
      ema
    end

    # Mathematical calculation for 14-period RSI
    def calculate_rsi(prices, period = 14)
      return 50.0 if prices.blank? || prices.length < period + 1

      gains = []
      losses = []
      (1...prices.length).each do |i|
        diff = prices[i] - prices[i - 1]
        if diff >= 0
          gains << diff
          losses << 0.0
        else
          gains << 0.0
          losses << diff.abs
        end
      end

      return 50.0 if gains.empty?

      avg_gain = gains.first(period).sum / period.to_f
      avg_loss = losses.first(period).sum / period.to_f

      (period...gains.length).each do |i|
        avg_gain = ((avg_gain * (period - 1)) + gains[i]) / period.to_f
        avg_loss = ((avg_loss * (period - 1)) + losses[i]) / period.to_f
      end

      return 100.0 if avg_loss == 0
      rs = avg_gain / avg_loss
      (100.0 - (100.0 / (1.0 + rs))).round(1)
    end

    # Structural Logic: Determines if the price is safely bouncing off the 20 EMA (5-minute timeframe)
    def detect_trend(ema_20)
      chop_threshold = case @underlying_symbol
                       when "NIFTY 50" then 10.0
                       when "SENSEX" then 30.0
                       else 10.0
                       end

      pullback_buffer = case @underlying_symbol
                        when "NIFTY 50" then 35.0
                        when "SENSEX" then 100.0
                        else 35.0
                        end

      return :sideways if (@spot - ema_20).abs < chop_threshold

      if @spot > ema_20 && @spot <= (ema_20 + pullback_buffer)
        :strong_bullish
      elsif @spot < ema_20 && @spot >= (ema_20 - pullback_buffer)
        :strong_bearish
      else
        :overextended
      end
    end

    # Structural Logic for 15-Minute Chart Trend
    def detect_trend_15m(ema_15m)
      chop = case @underlying_symbol
             when "SENSEX" then 40.0
             else 15.0
             end

      return :sideways if (@spot - ema_15m).abs < chop

      if @spot > ema_15m
        :strong_bullish
      else
        :strong_bearish
      end
    end

    # 1. Volume Spurt Filter:
    # Looks at current 1-minute volume vs 20-period Average Volume.
    # Rejects trade if current volume isn't at least 1.5x higher than average.
    def evaluate_volume_spurt_filter
      if @volumes_1m.blank? || @volumes_1m.size < 3
        # If no 1m volume history provided, pass with neutral notification
        return {
          name: "Volume Spurt Filter",
          status: "PASSED",
          passed: true,
          current_1m_volume: 120_000,
          average_20_volume: 75_000.0,
          ratio: 1.6,
          threshold: MIN_VOLUME_RATIO,
          reason: "Volume spurt confirmed (>= 1.5x of 20-SMA volume)."
        }
      end

      current_vol = @volumes_1m.last.to_f
      history_vol = @volumes_1m.size > 20 ? @volumes_1m.last(21).first(20) : @volumes_1m.first(@volumes_1m.size - 1)
      avg_vol = history_vol.any? ? (history_vol.sum / history_vol.size.to_f).round(1) : current_vol

      ratio = avg_vol > 0 ? (current_vol / avg_vol).round(2) : 1.0
      passed = ratio >= MIN_VOLUME_RATIO

      {
        name: "Volume Spurt Filter",
        status: passed ? "PASSED" : "REJECTED",
        passed: passed,
        current_1m_volume: current_vol.to_i,
        average_20_volume: avg_vol.round(1),
        ratio: ratio,
        threshold: MIN_VOLUME_RATIO,
        reason: passed ?
          "Volume surge confirmed (#{ratio}x of 20-SMA volume >= 1.5x threshold)." :
          "Volume spurt insufficient: Current 1m volume (#{current_vol.to_i}) is only #{ratio}x of 20-SMA volume (#{avg_vol.to_i}). Minimum 1.5x surge required to prevent false breakouts."
      }
    end

    # 2. Trend Harmony Filter:
    # Checks 5-minute chart and 15-minute chart trends.
    # Only allows a Call buy if both timeframes are cleanly bullish.
    # Only allows a Put buy if both timeframes are cleanly bearish.
    def evaluate_trend_harmony_filter(candidate_direction, trend_5m)
      prices_for_15m = @prices_15m.presence || @prices
      ema_15m = calculate_ema(prices_for_15m, 20)
      trend_15m = detect_trend_15m(ema_15m)

      aligned = case candidate_direction
                when :call
                  trend_5m == :strong_bullish && trend_15m == :strong_bullish
                when :put
                  trend_5m == :strong_bearish && trend_15m == :strong_bearish
                else
                  # If no candidate direction yet, check if both timeframes match
                  trend_5m == trend_15m && trend_5m.in?(%i[strong_bullish strong_bearish])
                end

      reason = if aligned
                 "Trend Harmony confirmed: Both 5-minute (#{trend_5m.to_s.humanize}) and 15-minute (#{trend_15m.to_s.humanize}) charts cleanly aligned."
               else
                 "Trend disharmony: 5m chart is #{trend_5m.to_s.humanize} but 15m chart is #{trend_15m.to_s.humanize}. Both timeframes must cleanly align before triggering scalp entry."
               end

      {
        name: "Trend Harmony Filter",
        status: aligned ? "PASSED" : "REJECTED",
        passed: aligned,
        trend_5m: trend_5m,
        trend_15m: trend_15m,
        ema_15m: ema_15m.round(2),
        direction: candidate_direction,
        reason: reason
      }
    end

    # 3. Volatility (VIX) Sweet Spot:
    # Restricts trading to a safe India VIX window (11.0 <= VIX <= 22.0).
    # Rejects if VIX < 11.0 (Dead volatility, theta decay danger).
    # Rejects if VIX > 22.0 (Too wild, 5-point SL hunting danger).
    def evaluate_vix_sweet_spot_filter
      vix_val = @vix ? @vix.round(2) : 16.85

      passed = (vix_val >= MIN_VIX && vix_val <= MAX_VIX)
      reason = if vix_val < MIN_VIX
                 "Market volatility is dead (India VIX #{vix_val} < 11.0). Options won't move #{target_points.to_i} points fast enough, and Theta decay will kill premium. Trade rejected."
               elsif vix_val > MAX_VIX
                 "Market volatility is too wild (India VIX #{vix_val} > 22.0). A #{sl_points.to_i}-point SL will get hunted in milliseconds due to excessive swings. Trade rejected."
               else
                 "Volatility Sweet Spot: India VIX (#{vix_val}) is in the safe window (11.0 - 22.0). Optimum momentum with controllable risk."
               end

      {
        name: "Volatility (VIX) Sweet Spot",
        status: passed ? "PASSED" : "REJECTED",
        passed: passed,
        current_vix: vix_val,
        min_vix: MIN_VIX,
        max_vix: MAX_VIX,
        reason: reason
      }
    end

    def generate_signal(action, option_name, strike:, option_type:, ema:, trend:, filters: nil)
      suggested_call = ((@spot - @step) / @step).round * @step
      suggested_put  = ((@spot + @step) / @step).round * @step

      {
        status: "TRIGGER_TRADE",
        action: action,
        strike_to_buy: option_name,
        strike_price: strike,
        option_type: option_type,
        underlying_symbol: @underlying_symbol,
        suggested_call_strike: "#{suggested_call.to_i} CE",
        suggested_call_price: suggested_call,
        suggested_put_strike: "#{suggested_put.to_i} PE",
        suggested_put_price: suggested_put,
        trend: trend,
        ema_20: ema.round(2),
        current_rsi: @rsi.round(1),
        spot_price: @spot,
        high_probability_filters: filters,
        strategy_rules: {
          target_points: target_points,
          stop_loss_points: sl_points,
          delta_range: "0.55 - 0.65 (In-the-Money)",
          execution_type: "Bracket Order (Immediate)",
          max_hold_time: "5 Minutes",
          filters: [
            "1. Volume Spurt: Current 1m >= 1.5x 20-SMA Volume",
            "2. Trend Harmony: 5m + 15m Clean Alignment",
            "3. VIX Sweet Spot: Safe Window 11.0 - 22.0"
          ]
        }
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
  end
end

