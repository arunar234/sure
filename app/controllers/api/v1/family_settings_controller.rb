# frozen_string_literal: true

class Api::V1::FamilySettingsController < Api::V1::BaseController
  ADMIN_ATTRIBUTES = %i[investment_contributions_as_spending].freeze
  ATTRIBUTES = %i[name currency country date_format timezone month_start_day].freeze

  before_action :ensure_read_scope
  before_action -> { authorize_scope!(:read_write) }, only: :update
  before_action :reject_guest_writes!, only: :update

  def show
    @family = current_resource_owner.family
  end

  # Members change the household's general preferences, as on the web
  # Preferences page; only admins change how investments count.
  def update
    @family = current_resource_owner.family
    attrs = params.require(:family_settings).permit(*ATTRIBUTES, *ADMIN_ATTRIBUTES)

    if (attrs.keys.map(&:to_sym) & ADMIN_ATTRIBUTES).any? && !current_resource_owner.admin?
      return render json: { error: "forbidden", message: "Only an admin can change that" }, status: :forbidden
    end

    if @family.update(attrs)
      render :show
    else
      render json: { error: "unprocessable_entity", message: @family.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end

  private

    def ensure_read_scope
      authorize_scope!(:read)
    end
end
