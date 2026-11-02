# frozen_string_literal: true

require "test_helper"

class OptionChainIntegrationTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in_as(@user)

    @nifty = Instrument.find_or_create_by!(symbol: "NIFTY 50") do |i|
      i.name = "Nifty 50 Index"
      i.instrument_type = "index"
      i.exchange = "NSE"
      i.last_price = 22800.0
      i.previous_close = 22750.0
      i.lot_size = 65
    end

    @sensex = Instrument.find_or_create_by!(symbol: "SENSEX") do |i|
      i.name = "BSE Sensex"
      i.instrument_type = "index"
      i.exchange = "BSE"
      i.last_price = 73800.0
      i.previous_close = 73200.0
      i.lot_size = 20
    end

    @vix = Instrument.find_or_create_by!(symbol: "INDIA VIX") do |i|
      i.name = "India VIX Volatility Index"
      i.instrument_type = "index"
      i.exchange = "NSE"
      i.last_price = 15.59
      i.change = 0.28
      i.change_percent = 1.87
    end
  end

  test "renders option chain with live metrics for NIFTY 50" do
    get option_chain_path(underlying: "NIFTY 50")
    assert_response :success

    assert_select "span", text: /NIFTY 50/
    assert_select "#oc-summary-pcr"
    assert_select "#oc-summary-vix"
    assert_select ".oc-table"
  end

  test "renders option chain for SENSEX and defaults to NIFTY 50 when BANKNIFTY is requested" do
    get option_chain_path(underlying: "SENSEX")
    assert_response :success
    assert_select "span", text: /SENSEX/

    # BANKNIFTY request should safely default to NIFTY 50 and not render BANKNIFTY options
    get option_chain_path(underlying: "BANKNIFTY")
    assert_response :success
    assert_select "span", text: /NIFTY 50/
    assert_select "a", text: "BANKNIFTY", count: 0
  end
end

