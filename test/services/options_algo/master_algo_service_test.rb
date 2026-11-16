# frozen_string_literal: true

require "test_helper"

module OptionsAlgo
  class MasterAlgoServiceTest < ActiveSupport::TestCase
    setup do
      @nifty = Instrument.find_or_create_by!(symbol: "NIFTY 50") do |i|
        i.name = "Nifty 50 Index"
        i.instrument_type = "index"
        i.exchange = "NSE"
        i.last_price = 22625.0
        i.previous_close = 22600.0
        i.lot_size = 65
      end
      @nifty.update!(last_price: 22625.0, previous_close: 22600.0)
    end

    test "collects all live market data and evaluates multi-factor criteria" do
      service = MasterAlgoService.new("NIFTY 50")
      metrics = service.evaluate

      assert_equal "NIFTY 50", metrics[:underlying_symbol]
      assert_equal 22625.0, metrics[:spot_price]
      assert_equal 22650.0, metrics[:strike_price], "ATM strike must be calibrated to 22650 for spot 22625"

      # Verify presence of the 3 core live market indicators plus consensus scenario
      factors = metrics[:factors]
      assert_includes factors.keys, :adx, "Must evaluate ADX trend strength"
      assert_includes factors.keys, :vwap, "Must evaluate intraday Anchored VWAP with SD bands"
      assert_includes factors.keys, :bollinger_bands, "Must evaluate Bollinger Bands multi-regime"
      assert_includes factors.keys, :market_trend, "Must evaluate Market Trend scenario"
      refute_includes factors.keys, :volume, "Old volume indicator must be removed"
      refute_includes factors.keys, :open_interest, "Old OI/PCR indicator must be removed"
      refute_includes factors.keys, :nifty_breadth, "Old breadth indicator must be removed"

      # Check ADX data
      assert factors[:adx][:adx] >= 0
      assert_not_nil factors[:adx][:plus_di]
      assert_not_nil factors[:adx][:minus_di]
      assert_not_nil factors[:adx][:strength]

      # Check VWAP data with SD Bands & 2-Day Context
      assert factors[:vwap][:vwap] > 0
      assert_not_nil factors[:vwap][:spread]
      assert_not_nil factors[:vwap][:sd_1_upper]
      assert_not_nil factors[:vwap][:sd_1_lower]
      assert_not_nil factors[:vwap][:channel]
      assert_not_nil factors[:vwap][:two_day_context]

      # Check Bollinger Bands data (Multi-Regime)
      assert factors[:bollinger_bands][:upper] > factors[:bollinger_bands][:lower]
      assert factors[:bollinger_bands][:middle] > 0
      assert_not_nil factors[:bollinger_bands][:percent_b]
      assert_not_nil factors[:bollinger_bands][:market_type]
      assert_not_nil factors[:bollinger_bands][:setup]
      assert_not_nil factors[:bollinger_bands][:setup_name]
      assert_not_nil factors[:bollinger_bands][:reason]

      # Check Market Trend Scenario
      assert_includes %w[BUY_CALL BUY_PUT WAIT], factors[:market_trend][:action]
      assert_not_nil factors[:market_trend][:scenario]

      # Check trade rules: strict 8 Target / 5 SL for Nifty 50
      assert_equal 8.0, metrics[:target_gain]
      assert_equal 5.0, metrics[:sl_points]
      assert_equal 8.0, metrics[:target_points]
      assert_equal 5.0, metrics[:stop_loss_points]
    end

    test "prefers BUY_CALL when Nifty 50 overall weighted ratio is in profit even if many smaller stocks are in loss" do
      # Simulate 12 advancing heavyweights (>50% weight) vs 22 declining stocks (<40% weight) -> overall points & ratio in PROFIT
      mock_data = NiftyCompaniesService.all_companies.each_with_index.map do |c, idx|
        pos = idx < 12
        chg = pos ? 1.5 : -0.3
        c.merge(
          change_percent: chg,
          change: (c[:live_price] * chg / 100.0).round(2),
          nifty_points_impact: ((c[:weight] / 100.0) * (chg / 100.0) * 24500.0).round(2)
        )
      end

      breadth = NiftyCompaniesService.live_breadth_summary(companies: mock_data)

      assert_operator breadth[:losing_count], :>, breadth[:gaining_count], "More individual stocks are in loss (#{breadth[:losing_count]} vs #{breadth[:gaining_count]})"
      assert_operator breadth[:profit_loss_ratio], :>, 1.0, "Overall weighted profit/loss ratio must be > 1.0"
      assert breadth[:in_profit], "Overall weighted ratio and points must be in PROFIT"
      assert_operator breadth[:overall_points_movement], :>, 0
      assert_equal "BUY_CALL", breadth[:recommended_action]
    end

    test "prefers BUY_PUT when Nifty 50 overall weighted points are in loss" do
      mock_data = NiftyCompaniesService.all_companies.each_with_index.map do |c, idx|
        chg = idx < 15 ? -1.4 : 0.2
        c.merge(
          change_percent: chg,
          change: (c[:live_price] * chg / 100.0).round(2),
          nifty_points_impact: ((c[:weight] / 100.0) * (chg / 100.0) * 24500.0).round(2)
        )
      end

      breadth = NiftyCompaniesService.live_breadth_summary(companies: mock_data)

      assert breadth[:in_loss]
      assert_operator breadth[:overall_points_movement], :<, 0
      assert_equal "BEARISH_LOSS", breadth[:bias]
      assert_equal "BUY_PUT", breadth[:recommended_action]
    end

    test "sensex uses 20 points target and 15 points stop loss while nifty uses 10 and 5" do
      Instrument.find_or_create_by!(symbol: "SENSEX") do |i|
        i.name = "BSE SENSEX Index"
        i.instrument_type = "index"
        i.exchange = "BSE"
        i.last_price = 78400.0
        i.previous_close = 78300.0
        i.lot_size = 20
      end
      Instrument.find_or_create_by!(symbol: "SENSEX 78400 CE") do |i|
        i.name = "SENSEX 78400 CE"
        i.instrument_type = "option_ce"
        i.underlying_symbol = "SENSEX"
        i.strike_price = 78400.0
        i.exchange = "BSE"
        i.last_price = 250.0
        i.previous_close = 240.0
        i.lot_size = 20
      end

      sensex_metrics = MasterAlgoService.current_metrics("SENSEX")
      assert_equal 20.0, sensex_metrics[:target_gain]
      assert_equal 15.0, sensex_metrics[:sl_points]
      assert_equal 20.0, sensex_metrics[:target_points]
      assert_equal 15.0, sensex_metrics[:stop_loss_points]
      assert_equal (sensex_metrics[:entry_price] + 20.0).round(2), sensex_metrics[:take_profit_target]
      assert_equal [(sensex_metrics[:entry_price] - 15.0).round(2), 0.50].max, sensex_metrics[:stop_loss_limit]

      nifty_metrics = MasterAlgoService.current_metrics("NIFTY 50")
      assert_equal 8.0, nifty_metrics[:target_points]
      assert_equal 5.0, nifty_metrics[:sl_points]
    end

    test "evaluates Bollinger Bands multi-regime strategy across squeeze breakout, range bounce, and trend pullback" do
      service = MasterAlgoService.new("NIFTY 50")
      metrics = service.evaluate
      bb = metrics[:factors][:bollinger_bands]

      assert_includes %w[CONSOLIDATING RANGE_BOUND TRENDING_UP TRENDING_DOWN TRENDING], bb[:market_type]
      assert_includes %w[SQUEEZE_BREAKOUT BOLLINGER_BOUNCE TREND_PULLBACK SQUEEZE_CONSOLIDATING RANGE_BOUND_OSCILLATING TREND_RIDING TREND_PULLBACK_DEEP NEUTRAL], bb[:setup]
      assert_includes %w[BUY_CALL BUY_PUT WAIT], bb[:signal]
      assert_not_nil bb[:stop_loss]
      assert_not_nil bb[:target]
      assert_not_nil bb[:reason]
    end
  end
end

