# frozen_string_literal: true

require "test_helper"

class InstitutionalFlowServiceTest < ActiveSupport::TestCase
  test "current_flow creates or updates today flow record with valid institutional metrics" do
    flow = InstitutionalFlowService.current_flow

    assert_not_nil flow
    assert_equal Date.current, flow.record_date
    assert_not_nil flow.fii_net
    assert_not_nil flow.dii_net
    assert_not_nil flow.total_net
    assert_not_nil flow.pcr_ratio
    assert_includes %w[STRONGLY_BULLISH BULLISH NEUTRAL BEARISH STRONGLY_BEARISH], flow.sentiment
    assert_not_nil flow.scalper_guidance
    assert flow.formatted_fii_net.include?("₹")
    assert flow.formatted_dii_net.include?("₹")
    assert flow.formatted_total_net.include?("₹")
  end

  test "heavyweights data is correctly tracked as JSON array" do
    flow = InstitutionalFlowService.current_flow
    assert flow.heavyweights_data.is_a?(Array)
  end

  test "strict scalper trade plan incorporates institutional sentiment and guidance" do
    service = OptionsAlgo::StrictScalperService.new(24500.0, 95.0, 85.0)
    plan = service.generate_trade_plan(direction: :call, entry_price: 95.0)

    assert_not_nil plan[:institutional_sentiment]
    assert_not_nil plan[:institutional_guidance]
    assert_equal 95.0, plan[:entry_price]
    assert_equal 105.0, plan[:take_profit_target] # 95.0 + 10 pts
    assert_equal 90.0, plan[:stop_loss_limit]     # 95.0 - 5 pts
    assert_equal 1, plan[:lot_size]
  end
end

