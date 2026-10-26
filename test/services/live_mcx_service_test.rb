# frozen_string_literal: true

require "test_helper"

class LiveMcxServiceTest < ActiveSupport::TestCase
  test "COMMODITY_CONFIG includes GOLD, GOLDM, SILVER, and CRUDEOIL" do
    assert LiveMcxService::COMMODITY_CONFIG.key?("GOLD")
    assert LiveMcxService::COMMODITY_CONFIG.key?("GOLDM")
    assert LiveMcxService::COMMODITY_CONFIG.key?("SILVER")
    assert LiveMcxService::COMMODITY_CONFIG.key?("CRUDEOIL")

    gold_cfg = LiveMcxService::COMMODITY_CONFIG["GOLD"]
    assert_equal "MCX", gold_cfg[:exchange]
    assert_equal "commodity", gold_cfg[:instrument_type]
    assert_equal 1, gold_cfg[:lot_size]
  end

  test "sync_live_mcx! creates or updates MCX instruments" do
    LiveMcxService.sync_live_mcx!(force: true)

    gold = Instrument.find_by(symbol: "GOLD")
    assert_not_nil gold
    assert_equal "MCX", gold.exchange
    assert_equal "commodity", gold.instrument_type
    assert gold.commodity?
    assert gold.last_price > 0

    goldm = Instrument.find_by(symbol: "GOLDM")
    assert_not_nil goldm
    assert_equal "MCX", goldm.exchange
    assert goldm.commodity?

    silver = Instrument.find_by(symbol: "SILVER")
    assert_not_nil silver
    assert_equal "MCX", silver.exchange

    crude = Instrument.find_by(symbol: "CRUDEOIL")
    assert_not_nil crude
    assert_equal "MCX", crude.exchange
  end

  test "historical_candles returns OHLCV structure with positive INR values" do
    gold = Instrument.find_or_create_by!(symbol: "GOLD") do |i|
      i.name = "MCX Gold 1kg Futures"
      i.exchange = "MCX"
      i.segment = "COMMODITY"
      i.instrument_type = "commodity"
      i.lot_size = 1
      i.tick_size = 1.0
      i.last_price = 123000.0
      i.open_price = 122500.0
      i.high_price = 123500.0
      i.low_price = 122000.0
      i.previous_close = 122500.0
      i.change = 500.0
      i.change_percent = 0.41
      i.volume = 1000
    end

    candles = LiveMcxService.historical_candles(gold, timeframe: "5m", count: 10)
    assert_kind_of Array, candles
    assert candles.size >= 5

    first_candle = candles.first
    assert first_candle.key?(:time)
    assert first_candle.key?(:open)
    assert first_candle.key?(:high)
    assert first_candle.key?(:low)
    assert first_candle.key?(:close)
    assert first_candle[:close] > 0
  end

  test "TradingHoursService handles MCX sessions correctly" do
    # Wednesday 8:00 PM IST (Active Evening MCX Session)
    wed_evening = Time.find_zone("Asia/Kolkata").local(2026, 10, 21, 20, 0, 0)
    assert TradingHoursService.in_mcx_trading_window?(wed_evening)
    assert_includes TradingHoursService.current_mcx_session_name(wed_evening), "Evening"

    # Sunday 8:00 PM IST (Weekend Closed)
    sun_evening = Time.find_zone("Asia/Kolkata").local(2026, 10, 25, 20, 0, 0)
    assert_not TradingHoursService.in_mcx_trading_window?(sun_evening)
    assert_includes TradingHoursService.current_mcx_session_name(sun_evening), "Closed"
  end
end

