class Holding < ApplicationRecord
  belongs_to :account
  belongs_to :instrument

  validates :quantity, numericality: { greater_than_or_equal_to: 0 }

  def current_price
    instrument.last_price
  end

  def invested_value
    (quantity * average_price).round(2)
  end

  def current_value
    (quantity * current_price).round(2)
  end

  def pnl
    (current_value - invested_value).round(2)
  end

  def pnl_percentage
    return 0.0 if invested_value.zero?

    ((pnl / invested_value) * 100).round(2)
  end
end

