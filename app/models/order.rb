class Order < ApplicationRecord
  belongs_to :account
  belongs_to :instrument

  ORDER_TYPES = %w[MARKET LIMIT SL SL-M].freeze
  TRANSACTION_TYPES = %w[BUY SELL].freeze
  PRODUCT_TYPES = %w[MIS CNC].freeze
  STATUSES = %w[PENDING EXECUTED CANCELLED REJECTED].freeze

  validates :order_id, presence: true, uniqueness: true
  validates :order_type, inclusion: { in: ORDER_TYPES }
  validates :transaction_type, inclusion: { in: TRANSACTION_TYPES }
  validates :product_type, inclusion: { in: PRODUCT_TYPES }
  validates :status, inclusion: { in: STATUSES }
  validates :quantity, numericality: { greater_than: 0 }

  validate :quantity_multiple_of_lot_size

  scope :pending, -> { where(status: "PENDING") }
  scope :executed, -> { where(status: "EXECUTED") }
  scope :cancelled, -> { where(status: "CANCELLED") }
  scope :rejected, -> { where(status: "REJECTED") }
  scope :recent, -> { order(created_at: :desc) }
  scope :today, -> { where(created_at: Time.current.all_day) }

  before_validation :generate_order_id, on: :create

  def buy?
    transaction_type == "BUY"
  end

  def sell?
    transaction_type == "SELL"
  end

  def pending?
    status == "PENDING"
  end

  def executed?
    status == "EXECUTED"
  end

  def total_order_value
    (quantity * (executed? ? average_price : price)).round(2)
  end

  private

  def generate_order_id
    self.order_id ||= "ORD-#{Time.current.strftime('%Y%m%d')}-#{SecureRandom.hex(4).upcase}"
  end

  def quantity_multiple_of_lot_size
    return unless instrument && quantity.present?

    if (quantity % instrument.lot_size) != 0
      errors.add(:quantity, "must be a multiple of lot size (#{instrument.lot_size})")
    end
  end
end

