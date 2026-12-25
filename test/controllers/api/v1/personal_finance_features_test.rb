# frozen_string_literal: true

require "test_helper"

# The endpoints behind the app's alerts, goals, vesting, tax year and receipts.
class Api::V1::PersonalFinanceFeaturesTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @user.api_keys.active.destroy_all
    @write = { "X-Api-Key" => ApiKey.create!(user: @user, name: "W", scopes: [ "read_write" ], source: "mobile", display_key: "w_#{SecureRandom.hex(8)}").plain_key }
    @read = { "X-Api-Key" => ApiKey.create!(user: @user, name: "R", scopes: [ "read" ], source: "web", display_key: "r_#{SecureRandom.hex(8)}").plain_key }
    @other = families(:empty)
  end

  test "alerts list, read and settings" do
    alert = @family.alerts.create!(kind: "large_charge", title: "A", body: "B", dedupe_key: "1")
    @other.alerts.create!(kind: "large_charge", title: "Theirs", body: "B", dedupe_key: "1")

    get api_v1_alerts_url, headers: @read
    assert_equal [ alert.id ], response.parsed_body["alerts"].map { |a| a["id"] }
    assert_equal 1, response.parsed_body["unread"]
    assert_equal 200, response.parsed_body["settings"]["large_charge_over"]

    post read_api_v1_alerts_url, headers: @write
    assert alert.reload.read_at
    assert_nil @other.alerts.sole.read_at

    patch settings_api_v1_alerts_url, params: { settings: { large_charge_over: "75", low_balance: false, admin: true } }, headers: @write, as: :json
    assert_equal 75, response.parsed_body["settings"]["large_charge_over"]
    assert_equal false, response.parsed_body["settings"]["low_balance"]
    assert_not response.parsed_body["settings"].key?("admin")

    patch settings_api_v1_alerts_url, params: { settings: { low_balance: false } }, headers: @read, as: :json
    assert_response :forbidden
  end

  test "goals can be made, changed, finished and removed" do
    account = accounts(:depository)
    post api_v1_goals_url, params: { goal: { name: "House", target_amount: 100_000, target_date: 1.year.from_now.to_date, account_ids: [ account.id ], allocations: { account.id => "500" } } }, headers: @write, as: :json
    assert_response :created
    goal = @family.goals.find(response.parsed_body["id"])
    assert_equal 500, response.parsed_body["accounts"].sole["allocated"]
    assert_operator response.parsed_body["monthly_needed"], :>, 0

    patch api_v1_goal_url(goal), params: { goal: { name: "Home", account_ids: [ account.id ] } }, headers: @write, as: :json
    assert_equal "Home", response.parsed_body["name"]
    assert_equal 500, goal.goal_accounts.sole.allocated_amount

    post transition_api_v1_goal_url(goal), params: { event: "pause" }, headers: @write, as: :json
    assert_equal "paused", response.parsed_body["state"]
    post transition_api_v1_goal_url(goal), params: { event: "destroy" }, headers: @write, as: :json
    assert_response :unprocessable_entity

    get api_v1_goals_url, headers: @read
    assert_includes response.parsed_body["goals"].map { |g| g["name"] }, "Home"

    delete api_v1_goal_url(goal), headers: @write
    assert_response :no_content
  end

  test "a goal can't use another family's account" do
    theirs = @other.accounts.create!(name: "X", balance: 5, currency: "USD", accountable: Depository.new)
    post api_v1_goals_url, params: { goal: { name: "House", target_amount: 100, account_ids: [ theirs.id ] } }, headers: @write, as: :json
    assert_response :unprocessable_entity
  end

  test "vests can be added and corrected, and a corrected guess stays" do
    post api_v1_stock_vests_url, params: { stock_vest: { symbol: "amzn", vests_on: "2027-02-16", shares: 82 } }, headers: @write, as: :json
    assert_response :created
    guess = @family.stock_vests.create!(symbol: "AMZN", vests_on: "2027-05-17", shares: 82, source: "projected")
    patch api_v1_stock_vest_url(guess), params: { stock_vest: { shares: 90 } }, headers: @write, as: :json
    assert_equal "manual", guess.reload.source

    get api_v1_stock_vests_url, headers: @read
    grant = response.parsed_body["grants"].sole
    assert_equal [ 82, 90 ], grant["vests"].map { |v| v["shares"].to_i }
    assert_equal false, grant["withholding_known"]

    theirs = @other.stock_vests.create!(symbol: "AMZN", vests_on: "2027-02-16", shares: 1)
    delete api_v1_stock_vest_url(theirs), headers: @write
    assert_response :not_found
  end

  test "a tax year has totals and a zip" do
    get api_v1_tax_year_url(Date.current.year), headers: @read
    assert_response :success
    assert response.parsed_body["sales"].key?("unknown_count")

    get export_api_v1_tax_year_url(Date.current.year), headers: @read
    assert_equal "application/zip", response.media_type

    get api_v1_tax_year_url("abcd"), headers: @read
    assert_response :unprocessable_entity
  end

  test "a receipt can be added, fetched and removed, and only photos and PDFs" do
    transaction = accounts(:depository).entries.create!(name: "Shop", date: Date.current, amount: 5, currency: "USD", entryable: Transaction.new).transaction

    post api_v1_transaction_attachments_url(transaction), params: { file: fixture_file_upload("profile_image.png", "image/png") }, headers: @write
    assert_response :created
    id = response.parsed_body["id"]

    get api_v1_transaction_url(transaction), headers: @read
    assert_equal [ id ], response.parsed_body["attachments"].map { |a| a["id"] }

    get api_v1_transaction_attachment_url(transaction, id), headers: @read
    assert_equal "image/png", response.media_type

    disguised = Rack::Test::UploadedFile.new(StringIO.new("<html><script>1</script></html>"), "image/png", original_filename: "x.png")
    post api_v1_transaction_attachments_url(transaction), params: { file: disguised }, headers: @write
    assert_response :unprocessable_entity

    delete api_v1_transaction_attachment_url(transaction, id), headers: @read
    assert_response :forbidden
    delete api_v1_transaction_attachment_url(transaction, id), headers: @write
    assert_response :no_content
  end

  test "another family's receipts are out of reach" do
    account = @other.accounts.create!(name: "X", balance: 0, currency: "USD", accountable: Depository.new)
    transaction = account.entries.create!(name: "Shop", date: Date.current, amount: 5, currency: "USD", entryable: Transaction.new).transaction
    post api_v1_transaction_attachments_url(transaction), params: { file: fixture_file_upload("profile_image.png", "image/png") }, headers: @write
    assert_response :not_found
  end
end
