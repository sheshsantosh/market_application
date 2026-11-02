# frozen_string_literal: true

require "test_helper"

class GrowwMarketFeedServiceTest < ActiveSupport::TestCase
  setup do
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
  end

  test "INDEX_MAP defines configurations for Nifty and Sensex" do
    assert GrowwMarketFeedService::INDEX_MAP.key?("NIFTY 50")
    assert_not GrowwMarketFeedService::INDEX_MAP.key?("BANKNIFTY")
    assert GrowwMarketFeedService::INDEX_MAP.key?("SENSEX")

    assert_equal "nifty", GrowwMarketFeedService::INDEX_MAP["NIFTY 50"][:slug]
    assert_equal "sp-bse-sensex", GrowwMarketFeedService::INDEX_MAP["SENSEX"][:slug]
  end

  test "fetch_quote returns valid live quote metadata for NIFTY 50" do
    quote = GrowwMarketFeedService.fetch_quote("NIFTY 50")
    assert_not_nil quote
    assert_equal "NIFTY 50", quote[:symbol]
    assert quote[:last_price].to_f > 0
    assert quote[:previous_close].to_f > 0
  end

  test "fetch_all_quotes returns data for active indices" do
    quotes = GrowwMarketFeedService.fetch_all_quotes(["NIFTY 50", "SENSEX"])
    assert quotes.key?("NIFTY 50")
    assert_not quotes.key?("BANKNIFTY")
    assert quotes.key?("SENSEX")

    assert quotes["NIFTY 50"][:last_price].to_f > 0
    assert quotes["SENSEX"][:last_price].to_f > 0
  end

  test "fetch_option_chain returns live derivative chain data" do
    data = GrowwMarketFeedService.fetch_option_chain("NIFTY 50")
    assert_not_nil data
    assert data.key?("livePrice")
    assert data.key?("optionChain")
  end

  test "LiveOptionChainService synchronizes real exchange options" do
    res = LiveOptionChainService.sync_index_options!("NIFTY 50", force: true)
    assert res, "Option chain sync should succeed"

    @nifty.reload
    assert @nifty.last_price > 0

    atm_strike = (@nifty.last_price / 50.0).round * 50
    ce = Instrument.find_by(underlying_symbol: "NIFTY 50", strike_price: atm_strike, instrument_type: "option_ce")
    pe = Instrument.find_by(underlying_symbol: "NIFTY 50", strike_price: atm_strike, instrument_type: "option_pe")

    assert_not_nil ce, "ATM CE option should be created"
    assert_not_nil pe, "ATM PE option should be created"
    assert ce.last_price > 0, "CE LTP should be positive"
    assert pe.last_price > 0, "PE LTP should be positive"
  end

  test "LiveOptionChainService does not sync BANKNIFTY options" do
    res = LiveOptionChainService.sync_index_options!("BANKNIFTY", force: true)
    assert_not res, "BANKNIFTY option sync should be rejected/false"
    assert_equal 0, Instrument.where(underlying_symbol: "BANKNIFTY").count
  end

  test "fetch_india_vix fetches live or fallback India VIX and updates instrument" do
    vix = GrowwMarketFeedService.fetch_india_vix
    assert vix.is_a?(Numeric)
    assert vix > 0

    vix_inst = Instrument.find_by(symbol: "INDIA VIX")
    assert_not_nil vix_inst
    assert vix_inst.last_price > 0
  end
end

