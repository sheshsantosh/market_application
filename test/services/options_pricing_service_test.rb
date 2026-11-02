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

  test "market data service has valid index config for NIFTY and SENSEX" do
    assert MarketDataService::INDEX_CONFIG.key?("NIFTY 50")
    assert MarketDataService::INDEX_CONFIG.key?("SENSEX")
    assert_not MarketDataService::INDEX_CONFIG.key?("BANKNIFTY")

    nifty_cfg = MarketDataService::INDEX_CONFIG["NIFTY 50"]
    sensex_cfg = MarketDataService::INDEX_CONFIG["SENSEX"]

    assert_equal 50, nifty_cfg[:step]
    assert_equal 100, sensex_cfg[:step]
    assert_equal 65, nifty_cfg[:lot_size]
    assert_equal 20, sensex_cfg[:lot_size]
  end

  test "generate_options_for_index creates symmetric CE and PE contracts" do
    sx = Instrument.find_or_create_by!(symbol: "SENSEX") do |i|
      i.name = "BSE Sensex Index"
      i.exchange = "BSE"
      i.instrument_type = "index"
      i.segment = "INDICES"
      i.lot_size = 20
      i.last_price = 73800.0
      i.previous_close = 74000.0
      i.change = -200.0
      i.change_percent = -0.27
    end

    MarketDataService.generate_options_for_index!(sx)

    ce_count = Instrument.where(underlying_symbol: "SENSEX", instrument_type: "option_ce").count
    pe_count = Instrument.where(underlying_symbol: "SENSEX", instrument_type: "option_pe").count

    assert ce_count >= 13
    assert_equal ce_count, pe_count

    # Check ATM option exists and has valid pricing and previous close
    atm_ce = Instrument.find_by(symbol: "SENSEX 73800 CE")
    assert_not_nil atm_ce
    assert atm_ce.last_price > 0
    assert atm_ce.previous_close > 0
    assert atm_ce.change < 0 # Underlying dropped -200, so CE dropped
  end

  test "live market tick updates both call and put option strike prices with Greek sensitivity" do
    nifty = Instrument.find_or_create_by!(symbol: "NIFTY 50") do |i|
      i.name = "Nifty 50 Index"
      i.exchange = "NSE"
      i.instrument_type = "index"
      i.segment = "INDICES"
      i.lot_size = 65
      i.last_price = 22700.0
      i.previous_close = 22700.0
    end
    nifty.update!(last_price: 22700.0, previous_close: 22700.0)

    MarketDataService.generate_options_for_index!(nifty)

    atm_ce = Instrument.find_by!(symbol: "NIFTY 22700 CE")
    atm_pe = Instrument.find_by!(symbol: "NIFTY 22700 PE")

    ce_price_initial = atm_ce.last_price.to_f
    pe_price_initial = atm_pe.last_price.to_f
    assert ce_price_initial > 0
    assert pe_price_initial > 0

    # 1. Spot moves UP (+50 points)
    nifty.update!(last_price: 22750.0)
    MarketDataService.update_options_pricing!(["NIFTY 50"])

    atm_ce.reload
    atm_pe.reload

    # Call should RISE, Put should FALL
    assert atm_ce.last_price > ce_price_initial, "Call price should increase when spot goes up"
    assert atm_pe.last_price < pe_price_initial, "Put price should decrease when spot goes up"

    # 2. Spot moves DOWN (-100 points to 22650.0)
    nifty.update!(last_price: 22650.0)
    MarketDataService.update_options_pricing!(["NIFTY 50"])

    atm_ce.reload
    atm_pe.reload

    # Call should FALL, Put should RISE
    assert atm_ce.last_price < ce_price_initial, "Call price should decrease when spot drops below initial"
    assert atm_pe.last_price > pe_price_initial, "Put price should increase when spot drops below initial"
  end

  test "open positions reflect live ticking prices and unrealized pnl" do
    account = Account.default_account
    nifty = Instrument.find_or_create_by!(symbol: "NIFTY 50") do |i|
      i.name = "Nifty 50 Index"
      i.exchange = "NSE"
      i.instrument_type = "index"
      i.segment = "INDICES"
      i.lot_size = 65
      i.last_price = 22700.0
      i.previous_close = 22700.0
    end
    MarketDataService.generate_options_for_index!(nifty)

    ce = Instrument.find_by!(symbol: "NIFTY 22700 CE")
    pe = Instrument.find_by!(symbol: "NIFTY 22700 PE")

    # Create test position for CE
    pos_ce = account.positions.find_or_create_by!(instrument: ce, product_type: "MIS") do |p|
      p.quantity = 65
      p.average_buy_price = ce.last_price.to_f
    end

    initial_pnl = pos_ce.unrealized_pnl

    # Spot moves +40 points -> CE price increases -> position P&L increases
    nifty.update!(last_price: 22740.0)
    MarketDataService.update_options_pricing!(["NIFTY 50"])

    pos_ce.reload
    assert pos_ce.instrument.last_price > ce.last_price
    assert pos_ce.unrealized_pnl > initial_pnl
  end
end

