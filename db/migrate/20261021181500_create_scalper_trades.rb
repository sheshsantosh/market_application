class CreateScalperTrades < ActiveRecord::Migration[8.1]
  def change
    create_table :scalper_trades do |t|
      t.references :account, null: false, foreign_key: true
      t.string :underlying_symbol, null: false, default: "NIFTY 50"
      t.decimal :strike_price, precision: 10, scale: 2, null: false
      t.string :status, null: false, default: "ACTIVE"
      t.decimal :combined_entry_price, precision: 12, scale: 2, null: false, default: 0.0
      t.decimal :take_profit_target, precision: 12, scale: 2, null: false, default: 0.0
      t.decimal :stop_loss_limit, precision: 12, scale: 2, null: false, default: 0.0
      t.decimal :current_combined_price, precision: 12, scale: 2, default: 0.0
      t.decimal :points_pnl, precision: 10, scale: 2, default: 0.0
      t.decimal :realized_pnl, precision: 12, scale: 2, default: 0.0
      t.references :ce_instrument, foreign_key: { to_table: :instruments }
      t.references :pe_instrument, foreign_key: { to_table: :instruments }
      t.decimal :ce_entry_price, precision: 12, scale: 2, default: 0.0
      t.decimal :pe_entry_price, precision: 12, scale: 2, default: 0.0
      t.decimal :ce_exit_price, precision: 12, scale: 2, default: 0.0
      t.decimal :pe_exit_price, precision: 12, scale: 2, default: 0.0
      t.integer :quantity, default: 25, null: false
      t.string :exit_reason
      t.boolean :auto_pilot, default: true, null: false
      t.text :execution_logs
      t.datetime :entered_at
      t.datetime :exited_at

      t.timestamps
    end

    add_index :scalper_trades, [:account_id, :status]
  end
end

