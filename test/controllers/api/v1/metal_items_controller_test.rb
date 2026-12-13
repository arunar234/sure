# frozen_string_literal: true

require "test_helper"

class Api::V1::MetalItemsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.api_keys.active.destroy_all
    @read_key = ApiKey.create!(user: @user, name: "R", scopes: [ "read" ], source: "web", display_key: "r_#{SecureRandom.hex(8)}")
    @write_key = ApiKey.create!(user: @user, name: "W", scopes: [ "read_write" ], source: "mobile", display_key: "w_#{SecureRandom.hex(8)}")
    Security.any_instance.stubs(:import_provider_prices).returns(0)
    MetalItem.security_for("gold").prices.create!(date: Date.current, price: 3700, currency: "USD")
  end

  test "adds an item into a gold account and values it" do
    assert_difference [ "MetalItem.count", "Account.count" ], 1 do
      post api_v1_metal_items_url, params: {
        metal_item: { metal: "gold", description: "22k necklace", weight: 31.1034768, unit: "g", purity: 0.916, paid_amount: 2500, bought_on: 1.month.ago.to_date }
      }, headers: api_headers(@write_key), as: :json
    end

    assert_response :created
    body = response.parsed_body
    assert_in_delta 0.916, body["pure_troy_ounces"], 0.0001
    assert_in_delta 3389.2, body["value"], 0.01
    assert_equal "Gold (physical)", Account.find(body["account_id"]).name
  end

  test "lists items with spot prices and totals" do
    account = MetalItem.account_for(@user.family, "gold")
    @user.family.metal_items.create!(account: account, metal: "gold", description: "Coin", weight: 1, unit: "ozt", paid_amount: 2000, bought_on: Date.current)

    get api_v1_metal_items_url, headers: api_headers(@read_key)

    assert_response :success
    body = response.parsed_body
    assert_equal 3700.0, body.dig("spot", "gold", "price")
    assert_equal 3700.0, body["total_value"]
    assert_equal 2000.0, body["total_paid"]
    assert_equal "Coin", body["items"].sole["description"]
  end

  test "rejects an invalid item" do
    post api_v1_metal_items_url, params: { metal_item: { metal: "gold", description: "", weight: 0, unit: "g", bought_on: Date.current } },
      headers: api_headers(@write_key), as: :json

    assert_response :unprocessable_entity
  end

  test "needs write scope to add" do
    post api_v1_metal_items_url, params: { metal_item: { metal: "gold", description: "x", weight: 1, unit: "g", bought_on: Date.current } },
      headers: api_headers(@read_key), as: :json

    assert_response :forbidden
  end

  test "removes an item" do
    account = MetalItem.account_for(@user.family, "gold")
    item = @user.family.metal_items.create!(account: account, metal: "gold", description: "Coin", weight: 1, unit: "ozt", bought_on: Date.current)

    delete api_v1_metal_item_url(item), headers: api_headers(@write_key)

    assert_response :no_content
    assert_not MetalItem.exists?(item.id)
  end

  test "can't touch another family's item" do
    other = families(:empty)
    account = MetalItem.account_for(other, "gold")
    item = other.metal_items.create!(account: account, metal: "gold", description: "Coin", weight: 1, unit: "ozt", bought_on: Date.current)

    delete api_v1_metal_item_url(item), headers: api_headers(@write_key)

    assert_response :not_found
    assert MetalItem.exists?(item.id)
  end

  private
    def api_headers(key)
      { "X-Api-Key" => key.plain_key }
    end
end
