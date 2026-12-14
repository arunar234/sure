require "test_helper"

class MobilePlaidLinksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @provider = mock("plaid")
    Provider::Registry.stubs(:plaid_provider_for_region).returns(@provider)
  end

  test "opens Link with a fresh link token for a valid pass, without a web session" do
    @provider.expects(:get_link_token).with { |args| args[:accountable_type] == "CreditCard" && args[:redirect_url] == accounts_url }
             .returns(OpenStruct.new(link_token: "link-sandbox-123"))

    get mobile_plaid_link_url(token: PlaidLinkHandoff.issue(user: @user, accountable_type: "CreditCard"))

    assert_response :success
    assert_includes response.body, "link-sandbox-123"
    assert_includes response.body, "auditor-app://plaid-link"
    assert_equal "1", cookies[:mobile_plaid_link]
  end

  test "adding accounts asks Plaid to let you pick new ones" do
    PlaidItem.any_instance.expects(:get_update_link_token).with { |args| args[:account_selection_enabled] == true }.returns("link-update")

    get mobile_plaid_link_url(token: PlaidLinkHandoff.issue(user: @user, plaid_item: plaid_items(:one), add_accounts: true))

    assert_response :success
    assert_includes response.body, "link-update"
  end

  test "an update without adding accounts keeps the same accounts" do
    PlaidItem.any_instance.expects(:get_update_link_token).with { |args| args[:account_selection_enabled] == false }.returns("link-update")

    get mobile_plaid_link_url(token: PlaidLinkHandoff.issue(user: @user, plaid_item: plaid_items(:one)))

    assert_response :success
  end

  test "an expired or forged pass says so" do
    get mobile_plaid_link_url(token: "forged")
    assert_response :gone
    assert_includes response.body, "expired"

    token = PlaidLinkHandoff.issue(user: @user)
    travel 31.minutes do
      get mobile_plaid_link_url(token: token)
      assert_response :gone
    end
  end

  test "the OAuth return to /accounts resumes Link when the app started it" do
    @provider.stubs(:get_link_token).returns(OpenStruct.new(link_token: "link-sandbox-123"))
    get mobile_plaid_link_url(token: PlaidLinkHandoff.issue(user: @user))

    get "/accounts?oauth_state_id=abc"

    assert_response :success
    assert_includes response.body, "receivedRedirectUri"
  end

  test "without the app's cookie, /accounts is the normal signed-in page" do
    get "/accounts?oauth_state_id=abc"
    assert_redirected_to new_session_url
  end

  test "completing exchanges the public token and creates the connection" do
    token = PlaidLinkHandoff.issue(user: @user, accountable_type: "CreditCard")
    @provider.expects(:exchange_public_token).with("public-123").returns(OpenStruct.new(item_id: "item_new", access_token: "access-new"))

    assert_difference "PlaidItem.count", 1 do
      post complete_mobile_plaid_link_url, params: {
        token: token, public_token: "public-123", metadata: { institution: { name: "Synchrony Bank", institution_id: "ins_999" } }
      }, as: :json
    end

    assert_response :success
    assert_equal "ok", response.parsed_body["status"]
    item = PlaidItem.order(:created_at).last
    assert_equal "Synchrony Bank", item.name
    assert_equal @user, item.owner
  end

  test "completing for a bank already connected asks first" do
    plaid_items(:one).update!(institution_id: "ins_1")
    @provider.expects(:exchange_public_token).never

    post complete_mobile_plaid_link_url, params: {
      token: PlaidLinkHandoff.issue(user: @user), public_token: "public-123", metadata: { institution: { name: "Test Bank", institution_id: "ins_1" } }
    }, as: :json

    assert_equal "duplicate", response.parsed_body["status"]
  end

  test "completing an update syncs the connection" do
    item = plaid_items(:one)
    PlaidItem.any_instance.expects(:sync_later_with_provider_refresh)

    post complete_mobile_plaid_link_url, params: { token: PlaidLinkHandoff.issue(user: @user, plaid_item: item), public_token: "x" }, as: :json

    assert_equal "ok", response.parsed_body["status"]
  end

  test "records why Link exited" do
    assert_difference "DebugLogEntry.count", 1 do
      post exit_mobile_plaid_link_url, params: {
        token: PlaidLinkHandoff.issue(user: @user),
        error: { error_type: "INSTITUTION_ERROR", error_code: "INSTITUTION_NOT_RESPONDING", display_message: "Try later" },
        metadata: { status: "institution_not_responding", link_session_id: "ls-1", institution: { name: "Amazon.com Store Card", institution_id: "ins_9" } }
      }, as: :json
    end

    assert_response :no_content
    entry = DebugLogEntry.order(:created_at).last
    assert_equal "INSTITUTION_NOT_RESPONDING", entry.metadata["error_code"]
    assert_equal "Amazon.com Store Card", entry.metadata["institution"]
  end

  test "a pass can't be used to complete without its token" do
    post complete_mobile_plaid_link_url, params: { token: "nope", public_token: "x" }, as: :json
    assert_response :gone
  end
end
