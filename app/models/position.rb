class Position < ApplicationRecord
  belongs_to :account
  belongs_to :instrument

  validates :product_type, inclusion: { in: %w[MIS CNC] }

  scope :open_positions, -> { where.not(quantity: 0) }
  scope :closed_positions, -> { where(quantity: 0) }

  def open?
    quantity != 0
  end

  def long?
    quantity > 0
  end

  def short?
    quantity < 0
  end

  def side
    return "BUY" if long?
    return "SELL" if short?
    "CLOSED"
  end

  def average_price
    long? ? average_buy_price : average_sell_price
  end

  def current_price
    instrument.last_price
  end

  def unrealized_pnl
    return 0.0 unless open?

    if long?
      ((current_price - average_buy_price) * quantity).round(2)
    else
      ((average_sell_price - current_price) * quantity.abs).round(2)
    end
  end

  def total_pnl
    (realized_pnl + unrealized_pnl).round(2)
  end

  def current_value
    (quantity.abs * current_price).round(2)
  end

  def pnl_percentage
    return 0.0 unless open? && average_price > 0

    base_cost = average_price * quantity.abs
    ((unrealized_pnl / base_cost) * 100).round(2)
  end
end

