class AddAutoSyncToAmazonAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :amazon_accounts, :session_cookies, :text
    add_column :amazon_accounts, :session_user_agent, :string
    add_column :amazon_accounts, :session_saved_at, :datetime
    add_column :amazon_accounts, :auto_sync_status, :string
    add_column :amazon_accounts, :auto_sync_checked_at, :datetime
    add_column :amazon_accounts, :auto_sync_error, :string
  end
end
