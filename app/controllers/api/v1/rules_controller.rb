# frozen_string_literal: true

class Api::V1::RulesController < Api::V1::BaseController
  include Pagy::Backend

  BOOLEAN_FILTERS = {
    "true" => true,
    "1" => true,
    "false" => false,
    "0" => false
  }.freeze
  RESOURCE_TYPES = %w[transaction].freeze

  before_action :ensure_read_scope
  before_action -> { authorize_scope!(:read_write) }, only: %i[create update destroy apply]
  before_action :reject_guest_writes!, only: %i[create update destroy apply]
  before_action :set_rule, only: %i[show update destroy apply]

  def index
    return render_invalid_resource_type_filter if invalid_resource_type_filter?

    @per_page = safe_per_page_param
    rules_query = current_resource_owner.family.rules
      .includes(:actions, conditions: :sub_conditions)
      .order(:created_at, :id)

    rules_query = rules_query.where(resource_type: params[:resource_type]) if params[:resource_type].present?
    if params[:active].present?
      active = parse_boolean_filter(params[:active])
      return if performed?

      rules_query = rules_query.where(active: active)
    end

    @pagy, @rules = pagy(
      rules_query,
      page: safe_page_param,
      limit: @per_page
    )

    render :index
  end

  def show
    render :show
  end

  def create
    @rule = current_resource_owner.family.rules.build(resource_type: "transaction")
    @rule.assign_attributes(rule_attributes)

    if @rule.save
      render :show, status: :created
    else
      render_validation_error(@rule.errors.full_messages.to_sentence)
    end
  end

  # Conditions and actions, when given, replace the rule's existing ones.
  def update
    @rule.assign_attributes(rule_attributes)

    if @rule.save
      @rule.reload
      render :show
    else
      render_validation_error(@rule.errors.full_messages.to_sentence)
    end
  end

  def destroy
    @rule.destroy!
    head :no_content
  end

  # Activates the rule and runs it against existing transactions.
  def apply
    @rule.update!(active: true)
    @rule.apply_later(ignore_attribute_locks: true)
    render :show, status: :accepted
  end

  private

    def rule_attributes
      permitted = params.require(:rule).permit(
        :name, :active, :effective_date, :stop_processing,
        conditions: [ :condition_type, :operator, :value, { sub_conditions: [ :condition_type, :operator, :value ] } ],
        actions: [ :action_type, :value, { value: [] } ]
      )

      attrs = permitted.except(:conditions, :actions).to_h

      if permitted.key?(:conditions)
        existing = @rule.conditions.select { |condition| condition.persisted? && condition.parent_id.nil? }
        attrs[:conditions_attributes] = existing.map { |condition| { id: condition.id, _destroy: true } } +
          Array(permitted[:conditions]).map do |condition|
            {
              condition_type: condition[:condition_type],
              operator: condition[:operator],
              value: condition[:value],
              sub_conditions_attributes: Array(condition[:sub_conditions]).map { |sub| sub.slice(:condition_type, :operator, :value).to_h }
            }
          end
      end

      if permitted.key?(:actions)
        existing = @rule.actions.select(&:persisted?)
        attrs[:actions_attributes] = existing.map { |action| { id: action.id, _destroy: true } } +
          Array(permitted[:actions]).map { |action| action.slice(:action_type, :value).to_h }
      end

      attrs
    end

    def set_rule
      @rule = current_resource_owner.family.rules
        .includes(:actions, conditions: :sub_conditions)
        .find(params[:id])
    end

    def ensure_read_scope
      authorize_scope!(:read)
    end

    def parse_boolean_filter(value)
      normalized = value.to_s.downcase
      return BOOLEAN_FILTERS[normalized] if BOOLEAN_FILTERS.key?(normalized)

      render_validation_error("active must be one of: true, false, 1, 0")
      nil
    end

    def invalid_resource_type_filter?
      params[:resource_type].present? && !params[:resource_type].in?(RESOURCE_TYPES)
    end

    def render_invalid_resource_type_filter
      render_validation_error("resource_type must be one of: #{RESOURCE_TYPES.join(", ")}")
    end
end
