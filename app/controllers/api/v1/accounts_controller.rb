# frozen_string_literal: true

class Api::V1::AccountsController < Api::V1::BaseController
  include Pagy::Backend

  # Ensure proper scope authorization for read access
  before_action :ensure_read_scope
  before_action -> { authorize_scope!(:write) }, only: %i[update sync]
  before_action :reject_guest_writes!, only: %i[update sync]
  before_action :set_manageable_account, only: %i[update sync]

  def index
    @per_page = safe_per_page_param

    @pagy, @accounts = pagy(
      accounts_scope.alphabetically,
      page: safe_page_param,
      limit: @per_page
    )

    render :index
  rescue => e
    Rails.logger.error "AccountsController#index error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    render json: {
      error: "internal_server_error",
      message: "An unexpected error occurred"
    }, status: :internal_server_error
  end

  def show
    unless valid_uuid?(params[:id])
      render json: {
        error: "not_found",
        message: "Account not found"
      }, status: :not_found
      return
    end

    @account = accounts_scope.find(params[:id])

    render :show
  rescue ActiveRecord::RecordNotFound
    render json: {
      error: "not_found",
      message: "Account not found"
    }, status: :not_found
  rescue => e
    Rails.logger.error "AccountsController#show error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    render json: {
      error: "internal_server_error",
      message: "An unexpected error occurred"
    }, status: :internal_server_error
  end

  # The account settings the mobile app edits:
  # PATCH /api/v1/accounts/:id { "name", "exclude_from_net_worth", "exclude_from_reports", "active" }
  def update
    Account.transaction do
      @account.update!(params.permit(:name, :exclude_from_net_worth, :exclude_from_reports))
      set_active(params[:active]) if params.key?(:active)
    end
    render :show
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: "validation_failed", message: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  # POST /api/v1/accounts/:id/sync — pull this account from its bank now
  def sync
    @account.sync_with_providers_later
    render :show, status: :accepted
  end

  private
    def set_manageable_account
      unless valid_uuid?(params[:id])
        return render json: { error: "not_found", message: "Account not found" }, status: :not_found
      end

      @account = current_resource_owner.family.accounts.accessible_by(current_resource_owner).find_by(id: params[:id])
      return render json: { error: "not_found", message: "Account not found" }, status: :not_found unless @account

      unless @account.permission_for(current_resource_owner).in?([ :owner, :full_control ])
        render json: { error: "forbidden", message: "You can't change this account" }, status: :forbidden
      end
    end

    def set_active(value)
      active = ActiveModel::Type::Boolean.new.cast(value)
      if active && @account.disabled?
        @account.enable!
      elsif !active && @account.active?
        @account.disable!
      end
    end

    def ensure_read_scope
      authorize_scope!(:read)
    end

    def accounts_scope
      scope = current_resource_owner.family.accounts
                                    .accessible_by(current_resource_owner)
                                    .includes(:accountable, account_providers: :provider)
      include_disabled_accounts? ? scope : scope.visible
    end

    def include_disabled_accounts?
      ActiveModel::Type::Boolean.new.cast(params[:include_disabled])
    end
end
