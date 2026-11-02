# frozen_string_literal: true

require "test_helper"

class TradingHoursServiceTest < ActiveSupport::TestCase
  test "continuous session 9:15 AM to 3:30 PM IST is within indices trading window" do
    # 9:14 AM - false
    time_before = Time.zone.parse("2026-10-21 09:14:00")
    assert_not TradingHoursService.in_indices_trading_window?(time_before)

    # 9:15 AM - true
    time_start = Time.zone.parse("2026-10-21 09:15:00")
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

    # 3:30 PM - true
    time_end = Time.zone.parse("2026-10-21 15:30:00")
    assert TradingHoursService.in_indices_trading_window?(time_end)

    # 3:31 PM - false
    time_after = Time.zone.parse("2026-10-21 15:31:00")
    assert_not TradingHoursService.in_indices_trading_window?(time_after)
  end

  test "market closed times are correctly identified" do
    # Pre-market before 9:15 AM
    pre_market = Time.zone.parse("2026-10-21 08:30:00")
    assert_not TradingHoursService.in_indices_trading_window?(pre_market)
    assert_equal :closed, TradingHoursService.active_market_segment(pre_market)
    assert_includes TradingHoursService.current_session_name(pre_market), "Pre-Market"

    # Post-market after 3:30 PM
    post_market = Time.zone.parse("2026-10-21 16:30:00")
    assert_not TradingHoursService.in_indices_trading_window?(post_market)
    assert_includes TradingHoursService.current_session_name(post_market), "Market Closed"

    # Night
    night = Time.zone.parse("2026-10-21 23:00:00")
    assert_not TradingHoursService.in_indices_trading_window?(night)
    assert_includes TradingHoursService.current_session_name(night), "Market Closed"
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
end
