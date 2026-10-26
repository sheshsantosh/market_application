# frozen_string_literal: true

require "test_helper"

class TradingHoursServiceTest < ActiveSupport::TestCase
  test "morning session 9:30 AM to 11:30 AM IST is within indices trading window" do
    # 9:29 AM - false
    time_before = Time.zone.parse("2026-10-21 09:29:00")
    assert_not TradingHoursService.in_indices_trading_window?(time_before)

    # 9:30 AM - true
    time_start = Time.zone.parse("2026-10-21 09:30:00")
    assert TradingHoursService.in_indices_trading_window?(time_start)

    # 10:30 AM - true
    time_mid = Time.zone.parse("2026-10-21 10:30:00")
    assert TradingHoursService.in_indices_trading_window?(time_mid)

    # 11:30 AM - true
    time_end = Time.zone.parse("2026-10-21 11:30:00")
    assert TradingHoursService.in_indices_trading_window?(time_end)

    # 11:31 AM - false
    time_after = Time.zone.parse("2026-10-21 11:31:00")
    assert_not TradingHoursService.in_indices_trading_window?(time_after)
  end

  test "afternoon session 1:00 PM to 3:30 PM IST is within indices trading window" do
    # 12:59 PM (12:59) - false
    time_before = Time.zone.parse("2026-10-21 12:59:00")
    assert_not TradingHoursService.in_indices_trading_window?(time_before)

    # 1:00 PM (13:00) - true
    time_start = Time.zone.parse("2026-10-21 13:00:00")
    assert TradingHoursService.in_indices_trading_window?(time_start)

    # 2:00 PM (14:00) - true
    time_mid = Time.zone.parse("2026-10-21 14:00:00")
    assert TradingHoursService.in_indices_trading_window?(time_mid)

    # 3:30 PM (15:30) - true
    time_end = Time.zone.parse("2026-10-21 15:30:00")
    assert TradingHoursService.in_indices_trading_window?(time_end)

    # 3:31 PM (15:31) - false
    time_after = Time.zone.parse("2026-10-21 15:31:00")
    assert_not TradingHoursService.in_indices_trading_window?(time_after)
  end

  test "evening session 6:00 PM to 10:00 PM IST is within gold trading window" do
    # 5:59 PM (17:59) - false
    time_before = Time.zone.parse("2026-10-21 17:59:00")
    assert_not TradingHoursService.in_gold_trading_window?(time_before)

    # 6:00 PM (18:00) - true
    time_start = Time.zone.parse("2026-10-21 18:00:00")
    assert TradingHoursService.in_gold_trading_window?(time_start)
    assert_equal :gold, TradingHoursService.active_market_segment(time_start)

    # 8:00 PM (20:00) - true
    time_mid = Time.zone.parse("2026-10-21 20:00:00")
    assert TradingHoursService.in_gold_trading_window?(time_mid)
    assert_includes TradingHoursService.current_session_name(time_mid), "Gold MCX Evening"

    # 10:00 PM (22:00) - true
    time_end = Time.zone.parse("2026-10-21 22:00:00")
    assert TradingHoursService.in_gold_trading_window?(time_end)

    # 10:01 PM (22:01) - false
    time_after = Time.zone.parse("2026-10-21 22:01:00")
    assert_not TradingHoursService.in_gold_trading_window?(time_after)
  end

  test "pauses between sessions are correctly identified" do
    # Mid-day pause between 11:30 AM and 1:00 PM
    midday = Time.zone.parse("2026-10-21 12:00:00")
    assert_not TradingHoursService.in_indices_trading_window?(midday)
    assert_not TradingHoursService.in_gold_trading_window?(midday)
    assert_equal :closed, TradingHoursService.active_market_segment(midday)
    assert_includes TradingHoursService.current_session_name(midday), "Mid-Day Pause"

    # Post-market pause between 3:30 PM and 6:00 PM
    post_equity = Time.zone.parse("2026-10-21 16:30:00")
    assert_not TradingHoursService.in_indices_trading_window?(post_equity)
    assert_not TradingHoursService.in_gold_trading_window?(post_equity)
    assert_includes TradingHoursService.current_session_name(post_equity), "Post-Market Pause"

    # Night pause between 10:00 PM and 9:30 AM
    night = Time.zone.parse("2026-10-21 23:00:00")
    assert_not TradingHoursService.in_indices_trading_window?(night)
    assert_not TradingHoursService.in_gold_trading_window?(night)
    assert_includes TradingHoursService.current_session_name(night), "Night Pause"
  end

  test "weekends are completely closed" do
    saturday_noon = Time.zone.parse("2026-10-24 12:00:00")
    assert_not TradingHoursService.in_indices_trading_window?(saturday_noon)
    assert_not TradingHoursService.in_gold_trading_window?(saturday_noon)
    assert_equal :closed, TradingHoursService.active_market_segment(saturday_noon)
  end
end
