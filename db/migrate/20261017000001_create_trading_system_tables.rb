class CreateTradingSystemTables < ActiveRecord::Migration[8.0]
  def change
    create_table :accounts do |t|
      t.string :name, default: "Demo Trading Account"
      t.string :account_number, default: "NIFTY-DEMO-01", null: false
      t.decimal :cash_balance, precision: 15, scale: 2, default: 1000000.00, null: false
      t.decimal :initial_balance, precision: 15, scale: 2, default: 1000000.00, null: false
      t.decimal :realized_pnl, precision: 15, scale: 2, default: 0.00, null: false

      t.timestamps
    end
    add_index :accounts, :account_number, unique: true

    create_table :instruments do |t|
      t.string :symbol, null: false
      t.string :name, null: false
      t.string :exchange, default: "NSE", null: false
      t.string :instrument_type, default: "index", null: false
      t.string :segment, default: "INDICES", null: false
      t.integer :lot_size, default: 1, null: false
      t.decimal :tick_size, precision: 8, scale: 2, default: 0.05, null: false
      t.decimal :strike_price, precision: 10, scale: 2
      t.date :expiry_date
      t.string :underlying_symbol
      t.decimal :last_price, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :open_price, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :high_price, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :low_price, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :previous_close, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :change, precision: 10, scale: 2, default: 0.00, null: false
      t.decimal :change_percent, precision: 8, scale: 2, default: 0.00, null: false
      t.bigint :volume, default: 0, null: false
      t.integer :open_interest, default: 0, null: false
      t.decimal :implied_volatility, precision: 8, scale: 2, default: 0.00, null: false
      t.boolean :is_favorite, default: false, null: false

      t.timestamps
    end
    add_index :instruments, :symbol, unique: true
    add_index :instruments, :underlying_symbol
    add_index :instruments, :instrument_type
    add_index :instruments, :exchange

    create_table :orders do |t|
      t.references :account, null: false, foreign_key: true
      t.references :instrument, null: false, foreign_key: true
      t.string :order_id, null: false
      t.string :order_type, null: false # MARKET, LIMIT, SL, SL-M
      t.string :transaction_type, null: false # BUY, SELL
      t.string :product_type, default: "MIS", null: false # MIS, CNC
      t.integer :quantity, null: false
      t.decimal :price, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :trigger_price, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :average_price, precision: 12, scale: 2, default: 0.00, null: false
      t.string :status, default: "PENDING", null: false # PENDING, EXECUTED, CANCELLED, REJECTED
      t.string :rejection_reason
      t.datetime :executed_at

      t.timestamps
    end
    add_index :orders, :order_id, unique: true
    add_index :orders, :status

    create_table :positions do |t|
      t.references :account, null: false, foreign_key: true
      t.references :instrument, null: false, foreign_key: true
      t.string :product_type, default: "MIS", null: false
      t.integer :quantity, default: 0, null: false
      t.integer :buy_quantity, default: 0, null: false
      t.integer :sell_quantity, default: 0, null: false
      t.decimal :average_buy_price, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :average_sell_price, precision: 12, scale: 2, default: 0.00, null: false
      t.decimal :realized_pnl, precision: 12, scale: 2, default: 0.00, null: false

      t.timestamps
    end
    add_index :positions, [:account_id, :instrument_id, :product_type], unique: true, name: "idx_positions_account_instrument_product"

    create_table :holdings do |t|
      t.references :account, null: false, foreign_key: true
      t.references :instrument, null: false, foreign_key: true
      t.integer :quantity, default: 0, null: false
      t.decimal :average_price, precision: 12, scale: 2, default: 0.00, null: false

      t.timestamps
    end
    add_index :holdings, [:account_id, :instrument_id], unique: true
  end
end

