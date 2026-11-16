class AddTrailingSlToScalperTrades < ActiveRecord::Migration[8.1]
  def change
    # trailing_sl: live trailing stop loss level (moves up with LTP, never down)
    # highest_price: peak LTP seen since entry – used to calculate trailing SL floor
    add_column :scalper_trades, :trailing_sl, :decimal, precision: 10, scale: 2
    add_column :scalper_trades, :highest_price, :decimal, precision: 10, scale: 2
  end
end
