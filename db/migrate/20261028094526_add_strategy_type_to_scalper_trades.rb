class AddStrategyTypeToScalperTrades < ActiveRecord::Migration[8.1]
  def change
    add_column :scalper_trades, :strategy_type, :string, default: "strict_1_2", null: false
  end
end
