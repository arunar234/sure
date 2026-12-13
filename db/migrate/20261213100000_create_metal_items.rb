class CreateMetalItems < ActiveRecord::Migration[8.1]
  def change
    create_table :metal_items, id: :uuid do |t|
      t.references :family, null: false, foreign_key: true, type: :uuid
      t.references :account, null: false, foreign_key: true, type: :uuid
      t.string :metal, null: false
      t.string :description, null: false
      t.decimal :weight, precision: 12, scale: 4, null: false
      t.string :unit, null: false, default: "g"
      t.decimal :purity, precision: 6, scale: 4, null: false, default: 1
      t.decimal :paid_amount, precision: 19, scale: 4
      t.string :currency, null: false, default: "USD"
      t.date :bought_on, null: false
      t.timestamps
    end
  end
end
