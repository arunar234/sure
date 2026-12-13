# frozen_string_literal: true

require "test_helper"

class Api::V1::FamilySettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.update!(
      currency: "SGD",
      enabled_currencies: [ "USD" ],
      locale: "en",
      date_format: "%Y-%m-%d",
      country: "SG",
      timezone: "Asia/Singapore",
      month_start_day: 15,
      moniker: "Family",
      default_account_sharing: "private"
    )

    @user.api_keys.active.destroy_all
    @api_key = ApiKey.create!(
      user: @user,
      name: "Test Read Key",
      scopes: [ "read" ],
      source: "web",
      display_key: "test_read_#{SecureRandom.hex(8)}"
    )
    Redis.new.del("api_rate_limit:#{@api_key.id}")
  end

  test "shows current family settings snapshot" do
    get api_v1_family_settings_url, headers: api_headers(@api_key)

    assert_response :success
    response_body = JSON.parse(response.body)

    assert_equal @family.id, response_body["id"]
    assert_equal @family.name, response_body["name"]
    assert_equal "SGD", response_body["currency"]
    assert_equal "en", response_body["locale"]
    assert_equal "%Y-%m-%d", response_body["date_format"]
    assert_equal "SG", response_body["country"]
    assert_equal "Asia/Singapore", response_body["timezone"]
    assert_equal 15, response_body["month_start_day"]
    assert_equal "Family", response_body["moniker"]
    assert_equal "private", response_body["default_account_sharing"]
    assert_equal true, response_body["custom_enabled_currencies"]
    assert_equal @family.enabled_currency_codes, response_body["enabled_currencies"]
    assert_equal @family.created_at.change(usec: 0), Time.iso8601(response_body["created_at"])
    assert_equal @family.updated_at.change(usec: 0), Time.iso8601(response_body["updated_at"])
    assert_not response_body.key?("stripe_customer_id")
    assert_not response_body.key?("vector_store_id")
  end

  test "requires authentication" do
    get api_v1_family_settings_url

    assert_response :unauthorized
  end

  test "requires read scope" do
    api_key_without_read = ApiKey.new(
      user: @user,
      name: "No Read Key",
      scopes: [],
      source: "web",
      display_key: "no_read_#{SecureRandom.hex(8)}"
    )
    api_key_without_read.save!(validate: false)

    get api_v1_family_settings_url, headers: api_headers(api_key_without_read)

    assert_response :forbidden
  ensure
    api_key_without_read&.destroy
  end


  test "updates preferences" do
    patch api_v1_family_settings_url,
      params: { family_settings: { date_format: "%m/%d/%Y", month_start_day: 1, timezone: "America/Los_Angeles", currency: "USD" } },
      headers: api_headers(write_key), as: :json

    assert_response :success
    @family.reload
    assert_equal "%m/%d/%Y", @family.date_format
    assert_equal 1, @family.month_start_day
    assert_equal "America/Los_Angeles", @family.timezone
    assert_equal "USD", @family.currency
    assert response.parsed_body.dig("options", "date_formats").any? { |f| f["value"] == "%m/%d/%Y" }
  end

  test "rejects an invalid month start day" do
    patch api_v1_family_settings_url, params: { family_settings: { month_start_day: 31 } },
      headers: api_headers(write_key), as: :json

    assert_response :unprocessable_entity
    assert_equal 15, @family.reload.month_start_day
  end

  test "needs write scope to update" do
    patch api_v1_family_settings_url, params: { family_settings: { month_start_day: 1 } },
      headers: api_headers(@api_key), as: :json

    assert_response :forbidden
  end

  test "only admins change how investment contributions count" do
    member = users(:family_member)
    member.update!(family: @family) unless member.family_id == @family.id
    member.api_keys.active.destroy_all
    key = ApiKey.create!(user: member, name: "Member", scopes: [ "read_write" ], source: "mobile", display_key: "member_#{SecureRandom.hex(8)}")

    patch api_v1_family_settings_url, params: { family_settings: { investment_contributions_as_spending: false } },
      headers: api_headers(key), as: :json

    assert_response :forbidden
    assert @family.reload.investment_contributions_as_spending
  end

  private

    def write_key
      @write_key ||= ApiKey.create!(user: @user, name: "Test Write Key", scopes: [ "read_write" ], source: "mobile",
                                    display_key: "test_write_#{SecureRandom.hex(8)}")
    end

    def api_headers(api_key)
      { "X-Api-Key" => api_key.plain_key }
    end
end
