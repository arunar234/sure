class AddExcludeFromNetWorthToAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :accounts, :exclude_from_net_worth, :boolean, null: false, default: false
  end
end
