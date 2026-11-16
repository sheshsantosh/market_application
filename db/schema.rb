# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_11_13_060248) do
  create_table "accounts", force: :cascade do |t|
    t.string "account_number", default: "NIFTY-DEMO-01", null: false
    t.decimal "cash_balance", precision: 15, scale: 2, default: "1000000.0", null: false
    t.datetime "created_at", null: false
    t.decimal "initial_balance", precision: 15, scale: 2, default: "1000000.0", null: false
    t.string "name", default: "Demo Trading Account"
    t.decimal "realized_pnl", precision: 15, scale: 2, default: "0.0", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id"
    t.index ["account_number"], name: "index_accounts_on_account_number", unique: true
    t.index ["user_id"], name: "index_accounts_on_user_id"
  end

  create_table "holdings", force: :cascade do |t|
    t.integer "account_id", null: false
    t.decimal "average_price", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.integer "instrument_id", null: false
    t.integer "quantity", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["account_id", "instrument_id"], name: "index_holdings_on_account_id_and_instrument_id", unique: true
    t.index ["account_id"], name: "index_holdings_on_account_id"
    t.index ["instrument_id"], name: "index_holdings_on_instrument_id"
  end

  create_table "institutional_flows", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.decimal "dii_buy", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "dii_net", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "dii_sell", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "fii_buy", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "fii_index_long_pct", precision: 6, scale: 2, default: "55.0", null: false
    t.decimal "fii_net", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "fii_sell", precision: 12, scale: 2, default: "0.0", null: false
    t.text "heavyweights_data"
    t.decimal "pcr_ratio", precision: 6, scale: 2, default: "1.0", null: false
    t.date "record_date", null: false
    t.text "scalper_guidance"
    t.string "scalper_signal", default: "OPTIMAL_FOR_STRADDLE", null: false
    t.string "sentiment", default: "NEUTRAL", null: false
    t.decimal "total_net", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "updated_at", null: false
    t.index ["record_date"], name: "index_institutional_flows_on_record_date", unique: true
  end

  create_table "instruments", force: :cascade do |t|
    t.decimal "change", precision: 10, scale: 2, default: "0.0", null: false
    t.decimal "change_percent", precision: 8, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.string "exchange", default: "NSE", null: false
    t.date "expiry_date"
    t.decimal "high_price", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "implied_volatility", precision: 8, scale: 2, default: "0.0", null: false
    t.string "instrument_key"
    t.string "instrument_type", default: "index", null: false
    t.boolean "is_favorite", default: false, null: false
    t.decimal "last_price", precision: 12, scale: 2, default: "0.0", null: false
    t.integer "lot_size", default: 1, null: false
    t.decimal "low_price", precision: 12, scale: 2, default: "0.0", null: false
    t.string "name", null: false
    t.integer "open_interest", default: 0, null: false
    t.decimal "open_price", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "previous_close", precision: 12, scale: 2, default: "0.0", null: false
    t.string "segment", default: "INDICES", null: false
    t.decimal "strike_price", precision: 10, scale: 2
    t.string "symbol", null: false
    t.decimal "tick_size", precision: 8, scale: 2, default: "0.05", null: false
    t.string "underlying_symbol"
    t.datetime "updated_at", null: false
    t.bigint "volume", default: 0, null: false
    t.index ["exchange"], name: "index_instruments_on_exchange"
    t.index ["instrument_type"], name: "index_instruments_on_instrument_type"
    t.index ["symbol"], name: "index_instruments_on_symbol", unique: true
    t.index ["underlying_symbol"], name: "index_instruments_on_underlying_symbol"
  end

  create_table "orders", force: :cascade do |t|
    t.integer "account_id", null: false
    t.decimal "average_price", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "executed_at"
    t.integer "instrument_id", null: false
    t.string "order_id", null: false
    t.string "order_type", null: false
    t.decimal "price", precision: 12, scale: 2, default: "0.0", null: false
    t.string "product_type", default: "MIS", null: false
    t.integer "quantity", null: false
    t.string "rejection_reason"
    t.string "status", default: "PENDING", null: false
    t.string "transaction_type", null: false
    t.decimal "trigger_price", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_orders_on_account_id"
    t.index ["instrument_id"], name: "index_orders_on_instrument_id"
    t.index ["order_id"], name: "index_orders_on_order_id", unique: true
    t.index ["status"], name: "index_orders_on_status"
  end

  create_table "positions", force: :cascade do |t|
    t.integer "account_id", null: false
    t.decimal "average_buy_price", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "average_sell_price", precision: 12, scale: 2, default: "0.0", null: false
    t.integer "buy_quantity", default: 0, null: false
    t.datetime "created_at", null: false
    t.integer "instrument_id", null: false
    t.string "product_type", default: "MIS", null: false
    t.integer "quantity", default: 0, null: false
    t.decimal "realized_pnl", precision: 12, scale: 2, default: "0.0", null: false
    t.integer "sell_quantity", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["account_id", "instrument_id", "product_type"], name: "idx_positions_account_instrument_product", unique: true
    t.index ["account_id"], name: "index_positions_on_account_id"
    t.index ["instrument_id"], name: "index_positions_on_instrument_id"
  end

  create_table "scalper_trades", force: :cascade do |t|
    t.integer "account_id", null: false
    t.boolean "auto_pilot", default: true, null: false
    t.decimal "ce_entry_price", precision: 12, scale: 2, default: "0.0"
    t.decimal "ce_exit_price", precision: 12, scale: 2, default: "0.0"
    t.integer "ce_instrument_id"
    t.decimal "combined_entry_price", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.decimal "current_combined_price", precision: 12, scale: 2, default: "0.0"
    t.datetime "entered_at"
    t.text "execution_logs"
    t.string "exit_reason"
    t.datetime "exited_at"
    t.decimal "highest_price", precision: 10, scale: 2
    t.decimal "pe_entry_price", precision: 12, scale: 2, default: "0.0"
    t.decimal "pe_exit_price", precision: 12, scale: 2, default: "0.0"
    t.integer "pe_instrument_id"
    t.decimal "points_pnl", precision: 10, scale: 2, default: "0.0"
    t.integer "quantity", default: 25, null: false
    t.decimal "realized_pnl", precision: 12, scale: 2, default: "0.0"
    t.string "status", default: "ACTIVE", null: false
    t.decimal "stop_loss_limit", precision: 12, scale: 2, default: "0.0", null: false
    t.string "strategy_type", default: "strict_1_2", null: false
    t.decimal "strike_price", precision: 10, scale: 2, null: false
    t.decimal "take_profit_target", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "trailing_sl", precision: 10, scale: 2
    t.string "underlying_symbol", default: "NIFTY 50", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id", "status"], name: "index_scalper_trades_on_account_id_and_status"
    t.index ["account_id"], name: "index_scalper_trades_on_account_id"
    t.index ["ce_instrument_id"], name: "index_scalper_trades_on_ce_instrument_id"
    t.index ["pe_instrument_id"], name: "index_scalper_trades_on_pe_instrument_id"
  end

  create_table "sessions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "ip_address"
    t.datetime "updated_at", null: false
    t.string "user_agent"
    t.integer "user_id", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.datetime "updated_at", null: false
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
  end

  add_foreign_key "accounts", "users"
  add_foreign_key "holdings", "accounts"
  add_foreign_key "holdings", "instruments"
  add_foreign_key "orders", "accounts"
  add_foreign_key "orders", "instruments"
  add_foreign_key "positions", "accounts"
  add_foreign_key "positions", "instruments"
  add_foreign_key "scalper_trades", "accounts"
  add_foreign_key "scalper_trades", "instruments", column: "ce_instrument_id"
  add_foreign_key "scalper_trades", "instruments", column: "pe_instrument_id"
  add_foreign_key "sessions", "users"
end
