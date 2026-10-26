class User < ApplicationRecord
  has_secure_password
  has_many :sessions, dependent: :destroy
  has_one :account, dependent: :destroy

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  validates :email_address, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :password, presence: true, length: { minimum: 6 }, on: :create

  after_create :setup_trading_account

  def trading_account
    account || create_account!(
      name: "#{email_address.split('@').first.capitalize} Trading Account",
      account_number: "TRADER-#{id.to_s.rjust(4, '0')}-#{SecureRandom.hex(2).upcase}",
      cash_balance: 1_000_000.00,
      initial_balance: 1_000_000.00,
      realized_pnl: 0.00
    )
  end

  private

  def setup_trading_account
    trading_account
  end
end
