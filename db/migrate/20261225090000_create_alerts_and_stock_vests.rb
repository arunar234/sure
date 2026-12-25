class CreateAlertsAndStockVests < ActiveRecord::Migration[8.1]
  def change
    create_table :alerts, id: :uuid do |t|
      t.references :family, null: false, foreign_key: true, type: :uuid
      t.string :kind, null: false
      t.string :title, null: false
      t.string :body, null: false
      t.jsonb :data, null: false, default: {}
      t.string :dedupe_key, null: false
      t.datetime :read_at
      t.timestamps
    end
    add_index :alerts, [ :family_id, :dedupe_key ], unique: true
    add_index :alerts, [ :family_id, :created_at ]

    create_table :stock_vests, id: :uuid do |t|
      t.references :family, null: false, foreign_key: true, type: :uuid
      t.string :symbol, null: false
      t.date :vests_on, null: false
      t.decimal :shares, precision: 19, scale: 4, null: false
      t.decimal :price, precision: 19, scale: 4
      t.decimal :tax_withheld, precision: 19, scale: 4
      t.string :source, null: false, default: "manual"
      t.timestamps
    end
    add_index :stock_vests, [ :family_id, :symbol, :vests_on, :shares ], unique: true, name: "index_stock_vests_on_identity"
  end
end
