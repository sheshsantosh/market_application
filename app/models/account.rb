class Account < ApplicationRecord
  belongs_to :user, optional: true
  has_many :orders, dependent: :destroy
  has_many :positions, dependent: :destroy
  has_many :holdings, dependent: :destroy
  has_many :scalper_trades, dependent: :destroy

  validates :account_number, presence: true, uniqueness: true
  validates :cash_balance, numericality: { greater_than_or_equal_to: 0 }

  def self.default_account
    default_user = User.find_by(email_address: "trader@nifty.com") || User.first
    if default_user&.account
      return default_user.account
    end

    find_or_create_by!(account_number: "NIFTY-DEMO-01") do |acc|
      acc.name = "Demo Trader (Nifty & Sensex)"
      acc.cash_balance = 1_000_000.00
      acc.initial_balance = 1_000_000.00
      acc.realized_pnl = 0.00
      acc.user = default_user if default_user
    end
  end

  def used_margin
    # Margin calculation: for open positions, Intraday (MIS) is ~20% of contract value, Delivery/Options is 100% of premium
    pos_margin = positions.select(&:open?).sum do |pos|
      val = pos.quantity.abs * pos.instrument.last_price
      pos.product_type == "MIS" ? (val * 0.20) : val
    end

    # Margin for pending BUY orders
    order_margin = orders.where(status: "PENDING", transaction_type: "BUY").sum do |ord|
      val = ord.quantity * ord.price
      ord.product_type == "MIS" ? (val * 0.20) : val
    end

    (pos_margin + order_margin).round(2)
  end

  def available_margin
    [(cash_balance + realized_pnl - used_margin).round(2), 0.0].max
  end

  def unrealized_pnl
    positions.select(&:open?).sum(&:unrealized_pnl).round(2)
  end

  def total_pnl
    (realized_pnl + unrealized_pnl).round(2)
  end

  def total_equity
    (cash_balance + realized_pnl + unrealized_pnl).round(2)
  end

  def reset_funds!
    transaction do
      orders.destroy_all
      positions.destroy_all
      scalper_trades.destroy_all
      holdings.destroy_all
      update!(
        cash_balance: initial_balance,
        realized_pnl: 0.00
      )
    end
  end
end

