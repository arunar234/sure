# Something worth interrupting for: a large charge, a bill about to be due, a
# refund that never arrived. Alert::Scanner writes them; the app lists them,
# and DeliverAlertJob pushes each once to the family's phones.
class Alert < ApplicationRecord
  KINDS = %w[large_charge payment_due refund_missing connection_broken low_balance].freeze

  belongs_to :family

  validates :kind, inclusion: { in: KINDS }
  validates :title, :body, :dedupe_key, presence: true

  scope :unread, -> { where(read_at: nil) }
  scope :recent, -> { order(created_at: :desc) }

  # Writes the alert unless its key was already used; true when it is new.
  def self.raise_once!(family:, kind:, key:, title:, body:, data: {})
    alert = family.alerts.create_or_find_by!(dedupe_key: key) do |a|
      a.assign_attributes(kind: kind, title: title, body: body, data: data)
    end
    alert.previously_new_record?
  end
end
