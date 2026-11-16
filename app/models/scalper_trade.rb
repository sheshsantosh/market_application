class ScalperTrade < ApplicationRecord
  belongs_to :account
  belongs_to :ce_instrument, class_name: "Instrument", optional: true
  belongs_to :pe_instrument, class_name: "Instrument", optional: true

  alias_attribute :exit_combined, :current_combined_price

  scope :active, -> { where(status: "ACTIVE") }
  scope :completed, -> { where(status: %w[PROFIT_EXIT STOP_LOSS_EXIT TIME_STOP_EXIT CANCELLED]) }
  scope :recent, -> { order(created_at: :desc) }
  scope :strict_1_2, -> { where(strategy_type: "strict_1_2") }
  scope :gamma_70_outlier, -> { where(strategy_type: "gamma_70_outlier") }

  serialize :execution_logs, coder: JSON, type: Array

  before_validation :ensure_logs_initialized

  def active?
    status == "ACTIVE"
  end

  def profit_exit?
    status == "PROFIT_EXIT"
  end

  def stop_loss_exit?
    status == "STOP_LOSS_EXIT"
  end

  def time_stop_exit?
    status == "TIME_STOP_EXIT"
  end

  def gamma_outlier?
    strategy_type == "gamma_70_outlier"
  end

  def strict_1_2?
    strategy_type != "gamma_70_outlier"
  end

  def live_ce_price
    ce_instrument&.last_price.to_f
  end

  def live_pe_price
    pe_instrument&.last_price.to_f
  end

  def live_combined_price
    # For single-leg gamma scalps (CE or PE only)
    if ce_instrument && pe_instrument
      (live_ce_price + live_pe_price).round(2)
    elsif ce_instrument
      live_ce_price
    elsif pe_instrument
      live_pe_price
    else
      current_combined_price.to_f
    end
  end

  def live_points_pnl
    return points_pnl.to_f unless active?

    (live_combined_price - combined_entry_price.to_f).round(2)
  end

  def live_percentage_return
    base = combined_entry_price.to_f
    return 0.0 if base <= 0

    ((live_points_pnl / base) * 100.0).round(2)
  end

  def live_pnl_amount
    return realized_pnl.to_f unless active?

    (live_points_pnl * quantity.to_i).round(2)
  end

  def seconds_in_trade
    return 0 unless entered_at

    (Time.current - entered_at).to_i
  end

  def append_log!(msg)
    self.execution_logs ||= []
    self.execution_logs << {
      "time" => Time.current.strftime("%H:%M:%S"),
      "message" => msg
    }
    # Keep only last 20 log events
    self.execution_logs = self.execution_logs.last(20)
    save! if persisted?
  end

  def as_live_json
    {
      id: id,
      strategy_type: strategy_type || "strict_1_2",
      underlying_symbol: underlying_symbol,
      strike_price: strike_price.to_f,
      status: status,
      combined_entry_price: combined_entry_price.to_f,
      take_profit_target: take_profit_target.to_f,
      stop_loss_limit: stop_loss_limit.to_f,
      trailing_sl: trailing_sl.to_f,
      highest_price: highest_price.to_f,
      current_combined_price: active? ? live_combined_price : current_combined_price.to_f,
      points_pnl: live_points_pnl,
      percentage_return: live_percentage_return,
      pnl_amount: live_pnl_amount,
      seconds_in_trade: seconds_in_trade,
      ce_symbol: ce_instrument&.symbol,
      pe_symbol: pe_instrument&.symbol,
      ce_ltp: live_ce_price,
      pe_ltp: live_pe_price,
      ce_entry_price: ce_entry_price.to_f,
      pe_entry_price: pe_entry_price.to_f,
      quantity: quantity,
      auto_pilot: auto_pilot,
      exit_reason: exit_reason,
      logs: execution_logs || [],
      entered_at: entered_at&.strftime("%H:%M:%S"),
      exited_at: exited_at&.strftime("%H:%M:%S")
    }
  end

  private

  def ensure_logs_initialized
    self.execution_logs ||= []
  end
end
