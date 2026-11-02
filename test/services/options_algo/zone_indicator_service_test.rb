# frozen_string_literal: true

require "test_helper"

class ZoneIndicatorServiceTest < ActiveSupport::TestCase
  setup do
    @nifty_spot = 24200.0
    # Price series with a gentle pullback to 20 EMA
    @history_bullish = [
      24100, 24120, 24140, 24160, 24180,
      24190, 24205, 24220, 24230, 24240,
      24235, 24225, 24215, 24210, 24212,
      24215, 24218, 24220, 24222, 24225
    ]
    @bearish_history = [
      24300, 24280, 24260, 24240, 24220,
      24210, 24190, 24170, 24160, 24150,
      24155, 24165, 24175, 24180, 24185,
      24182, 24180, 24175, 24170, 24165
    ]
  end

  test "calculates 20 EMA properly from price series" do
    service = OptionsAlgo::ZoneIndicatorService.new(@nifty_spot, @history_bullish, 58.0)
    ema = service.send(:calculate_ema, @history_bullish, 20)
    assert ema > 0
    assert (ema - 24200).abs < 100
  end

  test "calculates 14 RSI properly" do
    rising_prices = (1..25).map { |i| 100.0 + (i * 2.0) }
    service = OptionsAlgo::ZoneIndicatorService.new(150.0, rising_prices)
    rsi = service.send(:calculate_rsi, rising_prices, 14)
    assert rsi > 70.0 # Strongly rising prices should have high RSI
  end

  test "detects strong_bullish pullback zone when price is within pullback buffer above 20 EMA" do
    service = OptionsAlgo::ZoneIndicatorService.new(24225.0, @history_bullish, 58.0, underlying_symbol: "NIFTY 50")
    trend = service.send(:detect_trend, 24205.0)
    assert_equal :strong_bullish, trend
  end

  test "detects strong_bearish pullback zone when price is within pullback buffer below 20 EMA" do
    service = OptionsAlgo::ZoneIndicatorService.new(24185.0, @history_bullish, 40.0, underlying_symbol: "NIFTY 50")
    trend = service.send(:detect_trend, 24205.0)
    assert_equal :strong_bearish, trend
  end

  test "detects sideways choppy zone when price is too close to 20 EMA" do
    service = OptionsAlgo::ZoneIndicatorService.new(24202.0, @history_bullish, 50.0, underlying_symbol: "NIFTY 50")
    trend = service.send(:detect_trend, 24200.0) # difference is only 2 pts (< 10 threshold)
    assert_equal :sideways, trend
  end

  test "triggers BUY_CALL with 1-strike ITM option when pullback is bullish, RSI 55-65 and all 3 filters pass" do
    # Volume spurt: 20 periods with avg 50k, current 100k (2.0x >= 1.5x)
    volumes = Array.new(20, 50_000) + [100_000]
    service = OptionsAlgo::ZoneIndicatorService.new(
      24225.0,
      @history_bullish,
      58.0,
      underlying_symbol: "NIFTY 50",
      price_history_15m_json: @history_bullish,
      volume_history_1m_json: volumes,
      current_vix: 15.5
    )
    result = service.execute_scalp_logic

    assert_equal "TRIGGER_TRADE", result[:status]
    assert_equal "BUY_CALL", result[:action]
    assert_includes ["24150 CE", "24200 CE"], result[:strike_to_buy]
    assert_equal 10.0, result[:strategy_rules][:target_points]
    assert_equal 5.0, result[:strategy_rules][:stop_loss_points]
    assert result[:high_probability_filters][:all_passed]
    assert result[:high_probability_filters][:volume_spurt][:passed]
    assert result[:high_probability_filters][:trend_harmony][:passed]
    assert result[:high_probability_filters][:vix_sweet_spot][:passed]
  end

  test "triggers BUY_PUT with 1-strike ITM option when pullback is bearish, RSI 35-45 and all 3 filters pass" do
    volumes = Array.new(20, 50_000) + [90_000] # 1.8x surge
    service = OptionsAlgo::ZoneIndicatorService.new(
      24170.0,
      @bearish_history,
      40.0,
      underlying_symbol: "NIFTY 50",
      price_history_15m_json: @bearish_history,
      volume_history_1m_json: volumes,
      current_vix: 16.2
    )
    result = service.execute_scalp_logic

    assert_equal "TRIGGER_TRADE", result[:status]
    assert_equal "BUY_PUT", result[:action]
    assert_equal "24200 PE", result[:strike_to_buy]
    assert_equal 10.0, result[:strategy_rules][:target_points]
    assert_equal 5.0, result[:strategy_rules][:stop_loss_points]
    assert result[:high_probability_filters][:all_passed]
  end

  test "Volume Spurt Filter: rejects trade when 1m volume is less than 1.5x of 20-period average" do
    # Low volume breakout: avg is 50k, current is only 40k (0.8x < 1.5x)
    low_volumes = Array.new(20, 50_000) + [40_000]
    service = OptionsAlgo::ZoneIndicatorService.new(
      24225.0,
      @history_bullish,
      58.0,
      underlying_symbol: "NIFTY 50",
      price_history_15m_json: @history_bullish,
      volume_history_1m_json: low_volumes,
      current_vix: 15.0
    )
    result = service.execute_scalp_logic

    assert_equal "WAIT", result[:status]
    assert_includes result[:reason], "Volume spurt insufficient"
    refute result[:high_probability_filters][:volume_spurt][:passed]
    assert_equal 0.8, result[:high_probability_filters][:volume_spurt][:ratio]
  end

  test "Trend Harmony Filter: rejects Call buy when 5m is bullish but 15m is bearish" do
    volumes = Array.new(20, 50_000) + [100_000]
    # 15m prices are higher so 24225 spot is below 15m EMA (bearish 15m)
    bearish_15m = Array.new(20, 24350.0)

    service = OptionsAlgo::ZoneIndicatorService.new(
      24225.0,
      @history_bullish, # 5m is bullish
      58.0,
      underlying_symbol: "NIFTY 50",
      price_history_15m_json: bearish_15m, # 15m is bearish
      volume_history_1m_json: volumes,
      current_vix: 15.0
    )
    result = service.execute_scalp_logic

    assert_equal "WAIT", result[:status]
    assert_includes result[:reason], "Trend disharmony"
    refute result[:high_probability_filters][:trend_harmony][:passed]
  end

  test "Volatility Sweet Spot Filter: rejects trade when VIX is dead (< 11.0)" do
    volumes = Array.new(20, 50_000) + [100_000]
    service = OptionsAlgo::ZoneIndicatorService.new(
      24225.0,
      @history_bullish,
      58.0,
      underlying_symbol: "NIFTY 50",
      price_history_15m_json: @history_bullish,
      volume_history_1m_json: volumes,
      current_vix: 9.8 # VIX < 11.0
    )
    result = service.execute_scalp_logic

    assert_equal "WAIT", result[:status]
    assert_includes result[:reason], "volatility is dead"
    refute result[:high_probability_filters][:vix_sweet_spot][:passed]
  end

  test "Volatility Sweet Spot Filter: rejects trade when VIX is too wild (> 22.0)" do
    volumes = Array.new(20, 50_000) + [100_000]
    service = OptionsAlgo::ZoneIndicatorService.new(
      24225.0,
      @history_bullish,
      58.0,
      underlying_symbol: "NIFTY 50",
      price_history_15m_json: @history_bullish,
      volume_history_1m_json: volumes,
      current_vix: 25.4 # VIX > 22.0
    )
    result = service.execute_scalp_logic

    assert_equal "WAIT", result[:status]
    assert_includes result[:reason], "volatility is too wild"
    refute result[:high_probability_filters][:vix_sweet_spot][:passed]
  end

  test "returns WAIT status when market is choppy" do
    flat_history = Array.new(20, 24200.0)
    service = OptionsAlgo::ZoneIndicatorService.new(24201.0, flat_history, 50.0, underlying_symbol: "NIFTY 50")
    result = service.execute_scalp_logic

    assert_equal "WAIT", result[:status]
    assert_includes result[:reason], "choppy"
    assert_equal "24150 CE", result[:suggested_call_strike]
    assert_equal "24250 PE", result[:suggested_put_strike]
  end

  test "adapts strike intervals to NIFTY 50 and SENSEX" do
    nifty_service = OptionsAlgo::ZoneIndicatorService.new(22800.0, nil, 60.0, underlying_symbol: "NIFTY 50")
    assert_equal 50.0, nifty_service.step

    sx_service = OptionsAlgo::ZoneIndicatorService.new(78350.0, nil, 60.0, underlying_symbol: "SENSEX")
    assert_equal 100.0, sx_service.step
  end

  test "StrongZoneScalperService respects VIX Sweet Spot between 11.0 and 22.0" do
    # VIX 13.5 (sweet spot) -> trade generated
    bull_scalper = OptionsAlgo::StrongZoneScalperService.new(24200.0, trend_strength: :strong_bullish, current_vix: 13.5, underlying_symbol: "NIFTY 50")
    plan = bull_scalper.analyze_and_strike
    assert_equal "BUY_CALL", plan[:action]
    assert_equal "24150 CE", plan[:recommended_strike]

    # VIX 8.5 (dead) -> rejected
    dead_scalper = OptionsAlgo::StrongZoneScalperService.new(24200.0, trend_strength: :strong_bullish, current_vix: 8.5, underlying_symbol: "NIFTY 50")
    assert_equal "NO_TRADE", dead_scalper.analyze_and_strike[:action]
    assert_includes dead_scalper.analyze_and_strike[:reason], "dead"

    # VIX 26.0 (too wild) -> rejected
    wild_scalper = OptionsAlgo::StrongZoneScalperService.new(24200.0, trend_strength: :strong_bullish, current_vix: 26.0, underlying_symbol: "NIFTY 50")
    assert_equal "NO_TRADE", wild_scalper.analyze_and_strike[:action]
    assert_includes wild_scalper.analyze_and_strike[:reason], "too wild"
  end
end
