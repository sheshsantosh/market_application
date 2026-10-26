class AddInstrumentKeyToInstruments < ActiveRecord::Migration[8.1]
  def change
    add_column :instruments, :instrument_key, :string
  end
end
