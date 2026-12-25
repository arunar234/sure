# Pushes one alert to one phone.
class DeliverAlertJob < ApplicationJob
  queue_as :scheduled

  retry_on Apns::Client::TransientError, wait: :polynomially_longer, attempts: 5
  discard_on ActiveRecord::RecordNotFound

  def self.enqueue_for(alert)
    return unless Apns::Client.available?

    alert.family.users.includes(:push_subscriptions).find_each do |user|
      next unless user.active? && wanted?(alert, Alert::Settings.for(user))

      user.push_subscriptions.recent.find_each { |subscription| perform_later(alert_id: alert.id, push_subscription_id: subscription.id) }
    end
  end

  # The scan uses the family's lowest thresholds, so apply this person's.
  def self.wanted?(alert, settings)
    return false unless settings.wants?(alert.kind)

    case alert.kind
    when "large_charge" then alert.data["amount"].to_d >= settings["large_charge_over"]
    when "low_balance" then alert.data["amount"].to_d < settings["low_balance_under"]
    else true
    end
  end

  def perform(alert_id:, push_subscription_id:)
    alert = Alert.find(alert_id)
    subscription = PushSubscription.find(push_subscription_id)
    return unless subscription.user.family_id == alert.family_id && subscription.eligible?

    details = Alert::Settings.for(subscription.user)["show_details"]
    PushSubscription::Delivery.new(subscription).call do |client|
      client.deliver_alert(
        token: subscription.token,
        title: details ? alert.title : "Auditor",
        body: details ? alert.body : "Something needs a look. Open the app to see it.",
        alert_id: alert.id,
        data: alert.data.slice("transaction_id", "account_id", "destination"),
        badge: alert.family.alerts.unread.count
      )
    end
  end
end
