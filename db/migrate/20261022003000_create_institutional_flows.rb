class CreateInstitutionalFlows < ActiveRecord::Migration[8.1]
  def change
    create_table :institutional_flows do |t|
      t.date :record_date, null: false
      t.decimal :fii_buy, precision: 12, scale: 2, default: 0.0, null: false
      t.decimal :fii_sell, precision: 12, scale: 2, default: 0.0, null: false
      t.decimal :fii_net, precision: 12, scale: 2, default: 0.0, null: false
      t.decimal :dii_buy, precision: 12, scale: 2, default: 0.0, null: false
      t.decimal :dii_sell, precision: 12, scale: 2, default: 0.0, null: false
      t.decimal :dii_net, precision: 12, scale: 2, default: 0.0, null: false
      t.decimal :total_net, precision: 12, scale: 2, default: 0.0, null: false
      t.decimal :fii_index_long_pct, precision: 6, scale: 2, default: 55.0, null: false
      t.decimal :pcr_ratio, precision: 6, scale: 2, default: 1.0, null: false
      t.string :sentiment, default: "NEUTRAL", null: false
      t.string :scalper_signal, default: "OPTIMAL_FOR_STRADDLE", null: false
      t.text :scalper_guidance
      t.text :heavyweights_data

      t.timestamps
    end

    add_index :institutional_flows, :record_date, unique: true
  end
end

