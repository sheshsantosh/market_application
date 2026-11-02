require "test_helper"

class GammaOutlierServiceTest < ActiveSupport::TestCase
  setup do
    @nifty = instruments(:nifty) rescue Instrument.find_by(symbol: "NIFTY 50")
    @service = OptionsAlgo::GammaOutlierService.new("NIFTY 50")
  end

  test "calculates gamma in Black-Scholes pricing service" do
    pricing = OptionsPricingService.calculate(
      spot: 22700.0,
      strike: 22700.0,
      days_to_expiry: 5,
      volatility: 0.15
    )
    assert pricing[:gamma].present?
    assert pricing[:gamma] > 0
    assert_equal 0.5, (pricing[:call_delta] - 0.5).abs < 0.1 ? 0.5 : pricing[:call_delta]
  end

  test "enforces 70% target and -35% stop-loss logic" do
    entry_price = 100.0
    # +70% target should be 170.0
    status_target = @service.check_live_status(entry_price, 175.0, 60)
    assert_equal "EXECUTE_EXIT_PROFIT_70", status_target[:status]
    assert status_target[:points_gained] >= 70.0

    # -35% stop-loss should trigger at <= 65.0
    status_sl = @service.check_live_status(entry_price, 60.0, 60)
    assert_equal "EXECUTE_EXIT_STOP_LOSS", status_sl[:status]
    assert status_sl[:points_lost] >= 35.0

    # Normal hold
    status_hold = @service.check_live_status(entry_price, 120.0, 100)
    assert_equal "HOLD_POSITION", status_hold[:status]
  end

  test "enforces 5-minute (300 seconds) time-stop to prevent theta and IV decay" do
    entry_price = 100.0
    # Holding for 310 seconds should trigger TIME STOP exit
    status_time = @service.check_live_status(entry_price, 110.0, 310)
    assert_equal "EXECUTE_EXIT_TIME_STOP", status_time[:status]
    assert_match(/5-minute Time Stop/i, status_time[:exit_reason])
  end

  test "comparison matrix differentiates NIFTY and SENSEX point moves and slippage" do
    matrix = OptionsAlgo::GammaOutlierService.comparison_matrix
    assert matrix.is_a?(Array)
    point_move_row = matrix.find { |r| r[:metric] =~ /Point Value/i }
    assert point_move_row.present?
    assert_includes point_move_row[:sensex], "805 pts"
    assert_includes point_move_row[:impact], "300-600 pts"

    slippage_row = matrix.find { |r| r[:metric] =~ /Slippage/i }
    assert slippage_row.present?
    assert_includes slippage_row[:sensex], "2.00 to ₹5.00"
  end

  test "analyze returns probability metrics and inverted risk-reward warning" do
    analysis = @service.analyze
    assert_equal 70.0, analysis[:target_profit_percentage]
    assert_equal 35.0, analysis[:stop_loss_percentage]
    assert_equal 300, analysis[:max_holding_time_seconds]
    assert_equal 10.0, analysis[:max_capital_allocation_pct]

    prob = analysis[:probability_model]
    assert_includes prob[:occurrence_probability], "2.5%"
    assert_includes prob[:risk_reward_ratio], "2 : 1"
    assert_includes prob[:inverted_trap_description], "inverted"
  end
end
