# frozen_string_literal: true

require "test_helper"

class Api::V1::AmazonControllerTest < ActionDispatch::IntegrationTest
  PAYMENTS_URL = "https://www.amazon.com/cpe/yourpayments/transactions"
  PAYMENTS_HTML = "<body><div>September 30, 2026</div><div>Visa ****1234</div><div>+$5.00</div><div>Refund: Order #114-2222222-2222222</div></body>"

  setup do
    @user = users(:family_admin)
    @user.api_keys.active.destroy_all
    @read_key = create_key("read")
    @write_key = create_key("read_write")
  end

  test "requires authentication" do
    get api_v1_amazon_url
    assert_response :unauthorized

    post captures_api_v1_amazon_url, params: { account: "Arun", url: PAYMENTS_URL, html: PAYMENTS_HTML }, as: :json
    assert_response :unauthorized
  end

  test "shows the reconciliation with bucket labels and notes" do
    amazon = @user.family.amazon_accounts.create!(name: "Arun")
    amazon.orders.create!(order_number: "114-7777777-7777777", ordered_on: 1.week.ago.to_date, total: 55.19,
                          status: "Return started", items: [ { title: "Speaker Stands", status: "Return started", price: 55.19 } ])

    get api_v1_amazon_url, headers: api_headers(@read_key)
    assert_response :success

    body = response.parsed_body
    assert_equal [ "Arun" ], body["accounts"].map { |a| a["name"] }
    assert_equal AmazonAccount::Reconciliation::BUCKETS.map(&:to_s), body["buckets"].map { |b| b["key"] }
    assert_equal "Not shipped", body["buckets"].first["label"]

    row = body["rows"].find { |r| r["title"] == "Speaker Stands" }
    assert_equal "not_shipped", row["bucket"]
    assert_equal "Arun", row["amazon_account"]
    assert_predicate row["note"], :present?
  end

  test "is scoped to the user's family" do
    families(:empty).amazon_accounts.create!(name: "Someone else")

    get api_v1_amazon_url, headers: api_headers(@read_key)
    assert_empty response.parsed_body["accounts"]
  end

  test "stores and parses a captured page" do
    assert_difference -> { @user.family.amazon_accounts.count } => 1, -> { AmazonPaymentEvent.count } => 1 do
      post captures_api_v1_amazon_url, params: { account: "Arun", url: PAYMENTS_URL, html: PAYMENTS_HTML },
           headers: api_headers(@write_key), as: :json
    end

    assert_response :success
    body = response.parsed_body
    assert_equal "payments", body["kind"]
    assert_equal 1, body["new"]
    assert_nil body["error"]
  end

  test "capturing needs write access" do
    post captures_api_v1_amazon_url, params: { account: "Arun", url: PAYMENTS_URL, html: PAYMENTS_HTML },
         headers: api_headers(@read_key), as: :json
    assert_response :forbidden
  end

  test "reparse re-reads stored pages" do
    amazon = @user.family.amazon_accounts.create!(name: "Arun")
    amazon.page_captures.create!(url: PAYMENTS_URL, html: PAYMENTS_HTML, kind: "payments")

    assert_difference -> { AmazonPaymentEvent.count } => 1 do
      post reparse_api_v1_amazon_url, headers: api_headers(@write_key)
    end
    assert_response :no_content
  end


  test "saving a session keeps only Amazon cookies and queues a sync" do
    assert_enqueued_with(job: AmazonAutoSyncJob) do
      post session_api_v1_amazon_url, params: {
        account: "Arun",
        user_agent: "TestAgent",
        cookies: [
          { name: "session-token", value: "abc", domain: ".amazon.com", path: "/" },
          { name: "tracker", value: "x", domain: ".example.com", path: "/" }
        ]
      }, headers: api_headers(@write_key), as: :json
    end

    assert_response :success
    account = @user.family.amazon_accounts.find_by!(name: "Arun")
    assert_equal [ "session-token" ], account.session_cookie_list.map { |c| c["name"] }
    assert_equal "TestAgent", account.session_user_agent
    assert response.parsed_body.dig("auto_sync", "enabled")
    assert_not_includes response.body, "abc"
  end

  test "saving a session with no Amazon cookies is refused" do
    post session_api_v1_amazon_url, params: { account: "Arun", cookies: [ { name: "a", value: "b", domain: "evil.com" } ] },
      headers: api_headers(@write_key), as: :json

    assert_response :unprocessable_entity
  end

  test "saving a session needs write access" do
    post session_api_v1_amazon_url, params: { account: "Arun", cookies: [ { name: "a", value: "b", domain: ".amazon.com" } ] },
      headers: api_headers(@read_key), as: :json

    assert_response :forbidden
  end

  test "sync queues accounts that have a session" do
    with_session = @user.family.amazon_accounts.create!(name: "Arun")
    with_session.save_session!(cookies: [ { name: "s", value: "v", domain: ".amazon.com" } ], user_agent: nil)
    @user.family.amazon_accounts.create!(name: "No session")

    assert_enqueued_jobs 1, only: AmazonAutoSyncJob do
      post sync_api_v1_amazon_url, headers: api_headers(@write_key)
    end
    assert_response :accepted
  end

  test "lists recent orders with Whole Foods marked" do
    amazon = @user.family.amazon_accounts.create!(name: "Arun")
    amazon.orders.create!(order_number: "113-1111111-1111111", ordered_on: Date.current, total: 41.18, whole_foods: true,
                          items: [ { title: "Bananas" } ])

    get api_v1_amazon_url, headers: api_headers(@read_key)

    order = response.parsed_body["recent_orders"].sole
    assert order["whole_foods"]
    assert_equal "Bananas", order["items"].first["title"]
  end

  private
    def create_key(scope)
      ApiKey.create!(user: @user, name: "Amazon #{scope}", scopes: [ scope ], source: scope == "read" ? "web" : "mobile",
                     display_key: "amazon_#{scope}_#{SecureRandom.hex(8)}")
    end

    def api_headers(key)
      { "X-Api-Key" => key.plain_key }
    end
end
