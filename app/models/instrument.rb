class Instrument < ApplicationRecord
  has_many :orders, dependent: :restrict_with_error
  has_many :positions, dependent: :restrict_with_error
  has_many :holdings, dependent: :restrict_with_error

  validates :symbol, presence: true, uniqueness: true
  validates :name, presence: true
  validates :lot_size, numericality: { greater_than: 0 }

  scope :indices, -> { where(instrument_type: "index") }
  scope :equities, -> { where(instrument_type: "equity") }
  scope :commodities, -> { where(instrument_type: "commodity").or(where(exchange: "MCX")) }
  scope :mcx, -> { where(exchange: "MCX") }
  scope :options, -> { where(instrument_type: %w[option_ce option_pe]) }
  scope :call_options, -> { where(instrument_type: "option_ce") }
  scope :put_options, -> { where(instrument_type: "option_pe") }
  scope :favorites, -> { where(is_favorite: true) }

  scope :for_underlying, ->(underlying) { where(underlying_symbol: underlying) }

  def index?
    instrument_type == "index"
  end

  def equity?
    instrument_type == "equity"
  end

  def commodity?
    instrument_type == "commodity" || exchange == "MCX"
  end

  def option?
    instrument_type.start_with?("option")
  end

  def call_option?
    instrument_type == "option_ce"
  end

  def put_option?
    instrument_type == "option_pe"
  end

  def positive?
    change.to_f >= 0
  end

  def formatted_last_price
    sprintf("%.2f", last_price)
  end

  def formatted_change
    sign = change.to_f >= 0 ? "+" : ""
    "#{sign}#{sprintf('%.2f', change)} (#{sign}#{sprintf('%.2f', change_percent)}%)"
  end

  # Returns 5-level bid and ask depth for Market Depth DOM
  def market_depth
    spread = [tick_size, 0.05].max
    mid = last_price.to_f

    bids = (1..5).map do |i|
      price = (mid - (i * spread)).round(2)
      qty = (rand(10..200) * lot_size)
      orders_count = rand(1..15)
      { price: price, quantity: qty, orders: orders_count }
    end

    asks = (1..5).map do |i|
      price = (mid + (i * spread)).round(2)
      qty = (rand(10..200) * lot_size)
      orders_count = rand(1..15)
      { price: price, quantity: qty, orders: orders_count }
    end

    total_buy_qty = bids.sum { |b| b[:quantity] }
    total_sell_qty = asks.sum { |a| a[:quantity] }

    {
      bids: bids,
      asks: asks,
      total_buy_qty: total_buy_qty,
      total_sell_qty: total_sell_qty,
      buy_percentage: (total_buy_qty.to_f / [total_buy_qty + total_sell_qty, 1].max * 100).round(1),
      sell_percentage: (total_sell_qty.to_f / [total_buy_qty + total_sell_qty, 1].max * 100).round(1)
    }
  end
end

