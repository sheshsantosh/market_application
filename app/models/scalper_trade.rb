class ScalperTrade < ApplicationRecord
  belongs_to :account
  belongs_to :ce_instrument, class_name: "Instrument", optional: true
  belongs_to :pe_instrument, class_name: "Instrument", optional: true

  alias_attribute :exit_combined, :current_combined_price

  scope :active, -> { where(status: "ACTIVE") }
  scope :completed, -> { where(status: %w[PROFIT_EXIT STOP_LOSS_EXIT CANCELLED]) }
  scope :recent, -> { order(created_at: :desc) }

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

  def live_ce_price
    ce_instrument&.last_price.to_f
  end

  def live_pe_price
    pe_instrument&.last_price.to_f
  end

  def live_combined_price
    (live_ce_price + live_pe_price).round(2)
  end

  def live_points_pnl
    return points_pnl.to_f unless active?

    (live_combined_price - combined_entry_price.to_f).round(2)
  end

  def live_pnl_amount
    return realized_pnl.to_f unless active?

    (live_points_pnl * quantity.to_i).round(2)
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
      underlying_symbol: underlying_symbol,
      strike_price: strike_price.to_f,
      status: status,
      combined_entry_price: combined_entry_price.to_f,
      take_profit_target: take_profit_target.to_f,
      stop_loss_limit: stop_loss_limit.to_f,
      current_combined_price: active? ? live_combined_price : current_combined_price.to_f,
      points_pnl: live_points_pnl,
      pnl_amount: live_pnl_amount,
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
