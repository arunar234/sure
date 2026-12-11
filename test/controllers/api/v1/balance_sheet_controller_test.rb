# frozen_string_literal: true

require "test_helper"

class Api::V1::BalanceSheetControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @family = @user.family

    @user.api_keys.active.destroy_all

    @auth = ApiKey.create!(
      user: @user,
      name: "Test Read Key",
      scopes: [ "read" ],
      display_key: "test_ro_#{SecureRandom.hex(8)}",
      source: "mobile"
    )

    Redis.new.del("api_rate_limit:#{@auth.id}")
  end

  test "includes a net worth series for a requested period" do
    get "/api/v1/balance_sheet", params: { period: "last_30_days" }, headers: api_headers(@auth)

    assert_response :success
    series = JSON.parse(response.body)["net_worth_series"]
    assert_equal "last_30_days", series["period"]
    assert_operator series["values"].size, :>, 1
    assert series["values"].all? { |v| v.key?("date") && v["value"].is_a?(Numeric) }
  end

  test "rejects an unknown period" do
    get "/api/v1/balance_sheet", params: { period: "forever" }, headers: api_headers(@auth)
    assert_response :unprocessable_entity
  end

  test "should require authentication" do
    get "/api/v1/balance_sheet"
    assert_response :unauthorized
  end

  test "should return balance sheet with net worth data" do
    get "/api/v1/balance_sheet", headers: api_headers(@auth)

    assert_response :success
    response_body = JSON.parse(response.body)

    assert response_body.key?("currency")
    assert response_body.key?("net_worth")
    assert response_body.key?("assets")
    assert response_body.key?("liabilities")

    %w[net_worth assets liabilities].each do |field|
      assert response_body[field].key?("amount"), "#{field} should have amount"
      assert response_body[field].key?("currency"), "#{field} should have currency"
      assert response_body[field].key?("formatted"), "#{field} should have formatted"
    end
  end

  private

    def api_headers(auth)
      { "X-Api-Key" => auth.display_key }
    end
end
