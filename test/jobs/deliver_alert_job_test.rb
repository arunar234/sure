require "test_helper"

class DeliverAlertJobTest < ActiveJob::TestCase
  setup do
    @user = users(:family_admin)
    @subscription = @user.push_subscriptions.create!(token: "ab" * 32, environment: "sandbox", platform: "ios", last_registered_at: Time.current)
    @alert = @user.family.alerts.create!(kind: "large_charge", title: "$250.00 at Costco", body: "Checking", dedupe_key: "k", data: { amount: "250.0" })
    Apns::Client.stubs(:available?).returns(true)
  end

  test "queues for phones whose owner wants it at that amount" do
    assert_enqueued_jobs(1, only: DeliverAlertJob) { DeliverAlertJob.enqueue_for(@alert) }

    Alert::Settings.for(@user).update!(large_charge_over: 500)
    assert_no_enqueued_jobs(only: DeliverAlertJob) { DeliverAlertJob.enqueue_for(@alert.reload) }

    Alert::Settings.for(@user.reload).update!(large_charge_over: 100, large_charge: false)
    assert_no_enqueued_jobs(only: DeliverAlertJob) { DeliverAlertJob.enqueue_for(Alert.find(@alert.id)) }
  end

  test "sends the details, or nothing private when they are turned off" do
    ok = stub(ok?: true)
    Apns::Client.any_instance.expects(:deliver_alert).with { |args| args[:title] == "$250.00 at Costco" }.returns(ok)
    perform

    Alert::Settings.for(@user).update!(show_details: false)
    Apns::Client.any_instance.expects(:deliver_alert).with { |args| args[:title] == "Auditor" && args[:body].exclude?("Checking") }.returns(ok)
    perform
  end

  private
    def perform
      DeliverAlertJob.perform_now(alert_id: @alert.id, push_subscription_id: @subscription.id)
    end
end
