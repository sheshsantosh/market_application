require "test_helper"

class OrderExecutionServiceTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(
      email_address: "order_test_#{SecureRandom.hex(4)}@example.com",
      password: "password123",
      password_confirmation: "password123"
    )
    @account = @user.trading_account
    @instrument = Instrument.create!(
      symbol: "TEST_OPT_22500_CE",
      name: "Test Option 22500 CE",
      instrument_type: "option",
      exchange: "NSE",
      lot_size: 25,
      last_price: 100.0,
      previous_close: 95.0,
      open_price: 95.0,
      high_price: 110.0,
      low_price: 90.0,
      tick_size: 0.05
    )
  end

  test "buying then squaring off position correctly tracks average_buy_price and average_sell_price" do
    # Buy 25 qty at 100.0
    buy_order = @account.orders.create!(
      instrument: @instrument,
      transaction_type: "BUY",
      product_type: "MIS",
      order_type: "MARKET",
      quantity: 25,
      price: 100.0,
      trigger_price: 0.0,
      status: "PENDING"
    )
    OrderExecutionService.execute_order!(order: buy_order, execution_price: 100.0)

    pos = @account.positions.find_by(instrument: @instrument)
    assert_not_nil pos
    assert_equal 25, pos.quantity
    assert_equal 100.0, pos.average_buy_price.to_f
    assert_equal 0.0, pos.average_sell_price.to_f
    assert pos.open?

    # Sell 25 qty at 110.0 (Square off)
    sell_order = @account.orders.create!(
      instrument: @instrument,
      transaction_type: "SELL",
      product_type: "MIS",
      order_type: "MARKET",
      quantity: 25,
      price: 110.0,
      trigger_price: 0.0,
      status: "PENDING"
    )
    OrderExecutionService.execute_order!(order: sell_order, execution_price: 110.0)

    pos.reload
    assert_equal 0, pos.quantity
    assert_equal 100.0, pos.average_buy_price.to_f
    assert_equal 110.0, pos.average_sell_price.to_f
    assert_equal 250.0, pos.realized_pnl.to_f
    assert_not pos.open?
  end

  test "shorting then covering position correctly tracks average_sell_price and average_buy_price" do
    # Sell 25 qty at 120.0 (Short)
    short_order = @account.orders.create!(
      instrument: @instrument,
      transaction_type: "SELL",
      product_type: "MIS",
      order_type: "MARKET",
      quantity: 25,
      price: 120.0,
      trigger_price: 0.0,
      status: "PENDING"
    )
    OrderExecutionService.execute_order!(order: short_order, execution_price: 120.0)

    pos = @account.positions.find_by(instrument: @instrument)
    assert_not_nil pos
    assert_equal(-25, pos.quantity)
    assert_equal 120.0, pos.average_sell_price.to_f
    assert_equal 0.0, pos.average_buy_price.to_f

    # Cover 25 qty at 90.0 (Buy to cover)
    cover_order = @account.orders.create!(
      instrument: @instrument,
      transaction_type: "BUY",
      product_type: "MIS",
      order_type: "MARKET",
      quantity: 25,
      price: 90.0,
      trigger_price: 0.0,
      status: "PENDING"
    )
    OrderExecutionService.execute_order!(order: cover_order, execution_price: 90.0)

    pos.reload
    assert_equal 0, pos.quantity
    assert_equal 120.0, pos.average_sell_price.to_f
    assert_equal 90.0, pos.average_buy_price.to_f
    assert_equal 750.0, pos.realized_pnl.to_f
  end

  test "rejects orders for Bank Nifty instruments" do
    bn = Instrument.create!(
      symbol: "BANKNIFTY_TEST",
      underlying_symbol: "BANKNIFTY",
      name: "Bank Nifty Test",
      instrument_type: "option_ce",
      exchange: "NSE",
      lot_size: 30,
      last_price: 150.0
    )

    order = OrderExecutionService.place_order!(
      account: @account,
      instrument: bn,
      order_type: "MARKET",
      transaction_type: "BUY",
      product_type: "MIS",
      quantity: 30
    )

    assert_equal "REJECTED", order.status
    assert_includes order.rejection_reason, "disabled"
  ensure
    bn&.destroy
  end
end

