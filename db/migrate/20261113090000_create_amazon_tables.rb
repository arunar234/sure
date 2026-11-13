class CreateAmazonTables < ActiveRecord::Migration[8.1]
  def change
    create_table :amazon_accounts, id: :uuid do |t|
      t.references :family, null: false, foreign_key: true, type: :uuid
      t.string :name, null: false
      t.datetime :last_synced_at
      t.timestamps
    end
    add_index :amazon_accounts, [ :family_id, :name ], unique: true

    # Raw pages sent from the iPhone app's Amazon browser. Kept so parsers can be
    # fixed and re-run without asking the user to sync again.
    create_table :amazon_page_captures, id: :uuid do |t|
      t.references :amazon_account, null: false, foreign_key: true, type: :uuid
      t.string :kind, null: false
      t.string :url, null: false
      t.text :html, null: false
      t.datetime :parsed_at
      t.string :parse_error
      t.integer :records_found, null: false, default: 0
      t.integer :records_new, null: false, default: 0
      t.timestamps
    end

    create_table :amazon_orders, id: :uuid do |t|
      t.references :amazon_account, null: false, foreign_key: true, type: :uuid
      t.string :order_number, null: false
      t.date :ordered_on
      t.decimal :total, precision: 19, scale: 4
      t.string :currency, null: false, default: "USD"
      t.string :status
      t.boolean :whole_foods, null: false, default: false
      t.boolean :cancelled, null: false, default: false
      t.jsonb :items, null: false, default: []
      t.timestamps
    end
    add_index :amazon_orders, [ :amazon_account_id, :order_number ], unique: true

    # One row per line on Amazon's "Your Payments → Transactions" page or gift card
    # activity: what Amazon says it charged or refunded, and to which payment method.
    create_table :amazon_payment_events, id: :uuid do |t|
      t.references :amazon_account, null: false, foreign_key: true, type: :uuid
      t.string :source, null: false
      t.string :kind, null: false
      t.date :occurred_on, null: false
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.string :currency, null: false, default: "USD"
      t.string :payment_method
      t.string :card_last4
      t.string :order_number
      t.string :merchant_label
      t.boolean :pending, null: false, default: false
      t.string :fingerprint, null: false
      t.timestamps
    end
    add_index :amazon_payment_events, [ :amazon_account_id, :fingerprint ], unique: true
    add_index :amazon_payment_events, :order_number
  end
end
