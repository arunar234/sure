require "test_helper"

class Amazon::CapturesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "stores and parses a page, creating the Amazon account by name" do
    html = "<body><div>September 30, 2026</div><div>Visa ****1234</div><div>+$5.00</div><div>Refund: Order #114-2222222-2222222</div></body>"

    assert_difference -> { @user.family.amazon_accounts.count } => 1, -> { AmazonPaymentEvent.count } => 1 do
      post amazon_captures_path, params: { account: "Arun", url: "https://www.amazon.com/cpe/yourpayments/transactions", html: html }, as: :json
    end

    assert_response :success
    body = response.parsed_body
    assert_equal "payments", body["kind"]
    assert_equal 1, body["new"]
  end
end
