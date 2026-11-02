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
    end

    test "collects all live market data and evaluates multi-factor criteria" do
      service = MasterAlgoService.new("NIFTY 50")
      metrics = service.evaluate

      assert_equal "NIFTY 50", metrics[:underlying_symbol]
      assert_equal 22625.0, metrics[:spot_price]
      assert_equal 22650.0, metrics[:strike_price], "ATM strike must be calibrated to 22650 for spot 22625"

      # Verify presence of all required market live indicators
      factors = metrics[:factors]
      assert_includes factors.keys, :vix, "Must collect live VIX"
      assert_includes factors.keys, :volume, "Must evaluate volume spurt"
      assert_includes factors.keys, :greeks, "Must evaluate Delta and Theta Greeks"
      assert_includes factors.keys, :open_interest, "Must evaluate OI and PCR"
      assert_includes factors.keys, :institutional, "Must evaluate FII and DII flows"
      assert_includes factors.keys, :trend_harmony, "Must evaluate Trend Harmony"

      # Check VIX Sweet spot data
      assert_not_nil factors[:vix][:value]
      assert_equal 11.0, factors[:vix][:min]
      assert_equal 22.0, factors[:vix][:max]

      # Check Greeks
      assert factors[:greeks][:call_delta] > 0
      assert factors[:greeks][:put_delta] < 0
      assert_not_nil factors[:greeks][:call_theta]
      assert_not_nil factors[:greeks][:call_iv]

      # Check PCR
      assert factors[:open_interest][:pcr] > 0

      # Check FII/DII
      assert_not_nil factors[:institutional][:fii_net]
      assert_not_nil factors[:institutional][:dii_net]

      # Check trade rules: strict 10 Target / 5 SL
      assert_equal 10.0, metrics[:target_gain]
      assert_equal 5.0, metrics[:sl_points]
    end
  end
end

