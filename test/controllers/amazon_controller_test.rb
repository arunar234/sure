require "test_helper"

class AmazonControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
  end

  test "shows the empty state before anything is synced" do
    get amazon_path
    assert_response :success
  end

  test "renders each tab with data" do
    amazon = users(:family_admin).family.amazon_accounts.create!(name: "Arun")
    amazon.orders.create!(order_number: "114-7777777-7777777", ordered_on: 1.week.ago.to_date, total: 55.19,
                          status: "Return started", items: [ { title: "Speaker Stands", status: "Return started" } ])
    amazon.payment_events.create!(source: "payments", kind: "refund", occurred_on: 20.days.ago.to_date, amount: 8.76,
                                  card_last4: "1234", payment_method: "Visa ****1234", fingerprint: "x")

    %w[reconcile orders payments].each do |tab|
      get amazon_path(tab: tab)
      assert_response :success
    end
    get amazon_path(tab: "reconcile", bucket: "not_shipped")
    assert_select "p", text: "Speaker Stands"
  end

  test "offers the native sync button only inside the iPhone app" do
    users(:family_admin).family.amazon_accounts.create!(name: "Arun")

    get amazon_path
    assert_select "a[href='auditor-app://amazon-sync']", count: 0

    get amazon_path, headers: { "User-Agent" => "Mozilla/5.0 (iPhone) AuditorApp/1.0" }
    assert_select "a[href='auditor-app://amazon-sync']", count: 1
  end
end
