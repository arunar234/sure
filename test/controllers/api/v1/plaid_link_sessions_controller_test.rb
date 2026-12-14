# frozen_string_literal: true

require "test_helper"

class Api::V1::PlaidLinkSessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.api_keys.active.destroy_all
    @write_key = ApiKey.create!(user: @user, name: "W", scopes: [ "read_write" ], source: "mobile", display_key: "w_#{SecureRandom.hex(8)}")
    Provider::Registry.stubs(:plaid_provider_for_region).returns(mock("plaid"))
  end

  test "returns a link the app opens to connect a bank" do
    post api_v1_plaid_link_sessions_url, params: { accountable_type: "CreditCard" }, headers: api_headers(@write_key), as: :json

    assert_response :created
    url = URI.parse(response.parsed_body["url"])
    assert_equal "/mobile/plaid_link", url.path
    handoff = PlaidLinkHandoff.find(Rack::Utils.parse_query(url.query)["token"])
    assert_equal @user, handoff.user
    assert_equal "CreditCard", handoff.accountable_type
  end

  test "returns a link to update an existing connection" do
    post api_v1_plaid_link_sessions_url, params: { plaid_item_id: plaid_items(:one).id }, headers: api_headers(@write_key), as: :json

    token = Rack::Utils.parse_query(URI.parse(response.parsed_body["url"]).query)["token"]
    assert PlaidLinkHandoff.find(token).update?
  end

  test "returns a link to add accounts to a connection" do
    post api_v1_plaid_link_sessions_url, params: { plaid_item_id: plaid_items(:one).id, add_accounts: true }, headers: api_headers(@write_key), as: :json

    token = Rack::Utils.parse_query(URI.parse(response.parsed_body["url"]).query)["token"]
    assert PlaidLinkHandoff.find(token).add_accounts?
  end

  test "can't update another family's connection" do
    other = families(:empty).plaid_items.create!(name: "Other", plaid_id: "item_other", access_token: "tok")

    post api_v1_plaid_link_sessions_url, params: { plaid_item_id: other.id }, headers: api_headers(@write_key), as: :json

    assert_response :not_found
  end

  test "needs write scope" do
    read_key = ApiKey.create!(user: @user, name: "R", scopes: [ "read" ], source: "web", display_key: "r_#{SecureRandom.hex(8)}")
    post api_v1_plaid_link_sessions_url, params: { accountable_type: "Depository" }, headers: api_headers(read_key), as: :json
    assert_response :forbidden
  end

  private
    def api_headers(key)
      { "X-Api-Key" => key.plain_key }
    end
end
