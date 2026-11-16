# frozen_string_literal: true

require "test_helper"

class TradingHoursServiceTest < ActiveSupport::TestCase
  test "continuous session 9:30 AM to 3:15 PM IST is within indices trading window" do
    # 9:29 AM - false
    time_before = Time.zone.parse("2026-10-21 09:29:00")
    assert_not TradingHoursService.in_indices_trading_window?(time_before)

    # 9:30 AM - true
    time_start = Time.zone.parse("2026-10-21 09:30:00")
    assert TradingHoursService.in_indices_trading_window?(time_start)

    # 10:30 AM - true
    time_mid = Time.zone.parse("2026-10-21 10:30:00")
    assert TradingHoursService.in_indices_trading_window?(time_mid)

    # 12:00 PM (Mid-day continuous) - true
    time_midday = Time.zone.parse("2026-10-21 12:00:00")
    assert TradingHoursService.in_indices_trading_window?(time_midday)

    # 1:30 PM - true
    time_pm = Time.zone.parse("2026-10-21 13:30:00")
    assert TradingHoursService.in_indices_trading_window?(time_pm)

    # 3:15 PM - true
    time_end = Time.zone.parse("2026-10-21 15:15:00")
    assert TradingHoursService.in_indices_trading_window?(time_end)

    # 3:16 PM - false
    time_after = Time.zone.parse("2026-10-21 15:16:00")
    assert_not TradingHoursService.in_indices_trading_window?(time_after)
  end

  test "market closed times are correctly identified" do
    # Pre-market before 9:30 AM
    pre_market = Time.zone.parse("2026-10-21 08:30:00")
    assert_not TradingHoursService.in_indices_trading_window?(pre_market)
    assert_equal :closed, TradingHoursService.active_market_segment(pre_market)
    assert_includes TradingHoursService.current_session_name(pre_market), "Pre-Market"

    # Post-market after 3:15 PM
    post_market = Time.zone.parse("2026-10-21 16:30:00")
    assert_not TradingHoursService.in_indices_trading_window?(post_market)
    assert_includes TradingHoursService.current_session_name(post_market), "Session Closed"

    # Night
    night = Time.zone.parse("2026-10-21 23:00:00")
    assert_not TradingHoursService.in_indices_trading_window?(night)
    assert_includes TradingHoursService.current_session_name(night), "Session Closed"
  end

  test "market prices stay completely frozen when market is closed" do
    # When market is closed (e.g. 17:00 IST), update_live_market! must NOT mutate prices via simulated ticks
    post_market = Time.zone.parse("2026-10-21 17:00:00")
    travel_to post_market do
      assert_not TradingHoursService.in_indices_trading_window?

      nifty = Instrument.find_by(symbol: "NIFTY 50") || Instrument.create!(
        symbol: "NIFTY 50", name: "Nifty 50", exchange: "NSE", instrument_type: "index",
        segment: "INDEX", last_price: 22698.85, previous_close: 22753.2
      )
      orig_price = nifty.last_price.to_f

      # Call update_live_market multiple times
      MarketDataService.update_live_market!("NIFTY 50")
      MarketDataService.update_live_market!("NIFTY 50")

      nifty.reload
      assert_equal orig_price, nifty.last_price.to_f, "NIFTY price should not change when market is closed!"
    end
  end

  test "scheduled_index_for_day enforces Monday Tuesday Friday Nifty and Wednesday Thursday Sensex" do
    # Monday 2026-10-19
    mon = Time.zone.parse("2026-10-19 10:00:00")
    assert_equal "NIFTY 50", TradingHoursService.scheduled_index_for_day(mon)
    assert TradingHoursService.allowed_to_trade_index?("NIFTY 50", mon)
    assert_not TradingHoursService.allowed_to_trade_index?("SENSEX", mon)

    # Tuesday 2026-10-20
    tue = Time.zone.parse("2026-10-20 11:00:00")
    assert_equal "NIFTY 50", TradingHoursService.scheduled_index_for_day(tue)
    assert TradingHoursService.allowed_to_trade_index?("NIFTY 50", tue)
    assert_not TradingHoursService.allowed_to_trade_index?("SENSEX", tue)

    # Wednesday 2026-10-21
    wed = Time.zone.parse("2026-10-21 12:00:00")
    assert_equal "SENSEX", TradingHoursService.scheduled_index_for_day(wed)
    assert TradingHoursService.allowed_to_trade_index?("SENSEX", wed)
    assert_not TradingHoursService.allowed_to_trade_index?("NIFTY 50", wed)

    # Thursday 2026-10-22
    thu = Time.zone.parse("2026-10-22 13:00:00")
    assert_equal "SENSEX", TradingHoursService.scheduled_index_for_day(thu)
    assert TradingHoursService.allowed_to_trade_index?("SENSEX", thu)
    assert_not TradingHoursService.allowed_to_trade_index?("NIFTY 50", thu)

    # Friday 2026-10-23
    fri = Time.zone.parse("2026-10-23 14:00:00")
    assert_equal "NIFTY 50", TradingHoursService.scheduled_index_for_day(fri)
    assert TradingHoursService.allowed_to_trade_index?("NIFTY 50", fri)
    assert_not TradingHoursService.allowed_to_trade_index?("SENSEX", fri)
  end

  test "after_market_close detects 3:15 PM market close" do
    before_close = Time.zone.parse("2026-10-21 15:14:59")
    at_close     = Time.zone.parse("2026-10-21 15:15:00")
    after_close  = Time.zone.parse("2026-10-21 15:15:01")
    post_market  = Time.zone.parse("2026-10-21 16:00:00")

    assert_not TradingHoursService.after_market_close?(before_close)
    assert_not TradingHoursService.after_market_close?(at_close)
    assert TradingHoursService.after_market_close?(after_close)
    assert TradingHoursService.after_market_close?(post_market)
  end
end
