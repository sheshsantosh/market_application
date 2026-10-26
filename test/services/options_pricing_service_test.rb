require "test_helper"

class OptionsPricingServiceTest < ActiveSupport::TestCase
  test "skewed_iv returns realistic implied volatilities with skew" do
    spot = 22700.0
    base_iv = 0.138

    atm_put_iv = OptionsPricingService.skewed_iv(spot: spot, strike: 22700.0, option_type: :pe, base_iv: base_iv)
    otm_put_iv = OptionsPricingService.skewed_iv(spot: spot, strike: 22400.0, option_type: :pe, base_iv: base_iv)
    otm_call_iv = OptionsPricingService.skewed_iv(spot: spot, strike: 23000.0, option_type: :ce, base_iv: base_iv)

    # OTM Put IV should be higher than ATM due to downside volatility skew
    assert otm_put_iv > atm_put_iv
    assert otm_call_iv > base_iv
    assert otm_put_iv >= 0.08 && otm_put_iv <= 0.40
  end

  test "calculate produces consistent call and put premiums" do
    spot = 22700.0
    strike = 22700.0
    result = OptionsPricingService.calculate(spot: spot, strike: strike, days_to_expiry: 4.0, volatility: 0.14)

    assert result[:call_price] > 0
    assert result[:put_price] > 0
    assert_in_delta 0.5, result[:call_delta], 0.1
    assert_in_delta -0.5, result[:put_delta], 0.1
    assert_in_delta 1.0, (result[:call_delta] - result[:put_delta]), 0.05
  end

  test "market data service has valid index config for NIFTY, BANKNIFTY, and SENSEX" do
    assert MarketDataService::INDEX_CONFIG.key?("NIFTY 50")
    assert MarketDataService::INDEX_CONFIG.key?("BANKNIFTY")
    assert MarketDataService::INDEX_CONFIG.key?("SENSEX")

    nifty_cfg = MarketDataService::INDEX_CONFIG["NIFTY 50"]
    banknifty_cfg = MarketDataService::INDEX_CONFIG["BANKNIFTY"]
    sensex_cfg = MarketDataService::INDEX_CONFIG["SENSEX"]

    assert_equal 50, nifty_cfg[:step]
    assert_equal 100, banknifty_cfg[:step]
    assert_equal 100, sensex_cfg[:step]
    assert_equal 25, nifty_cfg[:lot_size]
    assert_equal 15, banknifty_cfg[:lot_size]
    assert_equal 10, sensex_cfg[:lot_size]
  end

  test "generate_options_for_index creates symmetric CE and PE contracts" do
    bn = Instrument.find_or_create_by!(symbol: "BANKNIFTY") do |i|
      i.name = "Nifty Bank Index"
      i.exchange = "NSE"
      i.instrument_type = "index"
      i.segment = "INDICES"
      i.lot_size = 15
      i.last_price = 54800.0
      i.previous_close = 55000.0
      i.change = -200.0
      i.change_percent = -0.36
    end

    MarketDataService.generate_options_for_index!(bn)

    ce_count = Instrument.where(underlying_symbol: "BANKNIFTY", instrument_type: "option_ce").count
    pe_count = Instrument.where(underlying_symbol: "BANKNIFTY", instrument_type: "option_pe").count

    assert ce_count >= 13
    assert_equal ce_count, pe_count

    # Check ATM option exists and has valid pricing and previous close
    atm_ce = Instrument.find_by(symbol: "BANKNIFTY 54800 CE")
    assert_not_nil atm_ce
    assert atm_ce.last_price > 0
    assert atm_ce.previous_close > 0
    assert atm_ce.change < 0 # Underlying dropped -200, so CE dropped
  end
end

