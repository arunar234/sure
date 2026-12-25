class AlertScanJob < ApplicationJob
  queue_as :scheduled

  def perform
    Family.find_each do |family|
      Alert::Scanner.new(family).run!.each { |alert| DeliverAlertJob.enqueue_for(alert) }
    rescue StandardError => e
      Rails.logger.error("Alert scan failed for family #{family.id}: #{e.class}: #{e.message}")
    end
  end
end
