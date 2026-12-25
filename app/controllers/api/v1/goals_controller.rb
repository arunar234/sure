# frozen_string_literal: true

# Savings goals backed by the balance of one or more accounts.
class Api::V1::GoalsController < Api::V1::BaseController
  TRANSITIONS = %w[pause resume complete reopen archive unarchive].freeze

  before_action -> { authorize_scope!(:read) }, only: %i[index show]
  before_action -> { authorize_scope!(:read_write) }, only: %i[create update destroy transition]
  before_action :reject_guest_writes!, only: %i[create update destroy transition]
  before_action :set_goal, only: %i[show update destroy transition]

  rescue_from ActiveRecord::RecordInvalid do |error|
    render_validation_error(error.record.errors.full_messages.to_sentence)
  end

  def index
    goals = Goal.prepared_for(family, scope: family.goals.where.not(state: "archived"))
    done, active = goals.partition(&:completed?)
    render json: { goals: (Goal.active_display_sort(active) + done).map { |goal| goal_json(goal) }, accounts: fundable_accounts.map { |a| { id: a.id, name: a.name, balance: a.balance.to_f } } }
  end

  def show
    render json: goal_json(@goal)
  end

  def create
    goal = family.goals.new(goal_params.merge(currency: family.primary_currency_code))
    Goal.transaction do
      requested_accounts.each { |account| goal.goal_accounts.build(account: account, allocated_amount: allocations[account.id]) }
      goal.save!
    end
    render json: goal_json(prepared(goal)), status: :created
  end

  def update
    Goal.transaction do
      @goal.assign_attributes(goal_params)
      sync_accounts if params[:goal].key?(:account_ids)
      @goal.save!
    end
    render json: goal_json(prepared(@goal))
  end

  def destroy
    @goal.destroy!
    head :no_content
  end

  def transition
    event = params[:event].to_s
    return render_validation_error("Unknown change") unless event.in?(TRANSITIONS)
    return render_validation_error("The goal can't do that now") unless @goal.public_send(:"may_#{event}?")

    @goal.public_send(:"#{event}!")
    render json: goal_json(prepared(@goal))
  end

  private
    def family
      current_resource_owner.family
    end

    def set_goal
      @goal = Goal.prepared_for(family, scope: family.goals.where(id: params[:id])).first or raise ActiveRecord::RecordNotFound
    end

    # Reloaded with its backing math, which is memoized per instance.
    def prepared(goal)
      Goal.prepared_for(family, scope: family.goals.where(id: goal.id)).first
    end

    def goal_params
      params.require(:goal).permit(:name, :target_amount, :target_date, :color, :icon, :notes)
    end

    def fundable_accounts
      @fundable_accounts ||= family.accounts.accessible_by(current_resource_owner).visible.where(accountable_type: Goal::FUNDABLE_ACCOUNT_TYPES).alphabetically.to_a
    end

    def requested_accounts
      ids = Array(params.dig(:goal, :account_ids)).map(&:to_s)
      fundable_accounts.select { |account| ids.include?(account.id) }
    end

    # { account id => amount set aside }; without one the whole balance counts.
    def allocations
      @allocations ||= (params.dig(:goal, :allocations)&.to_unsafe_h || {}).transform_values(&:presence)
    end

    def sync_accounts
      wanted = requested_accounts
      visible_ids = family.accounts.accessible_by(current_resource_owner).pluck(:id)
      @goal.goal_accounts.each { |link| link.mark_for_destruction if link.account_id.in?(visible_ids) && wanted.map(&:id).exclude?(link.account_id) }
      wanted.each do |account|
        link = @goal.goal_accounts.find { |l| l.account_id == account.id } || @goal.goal_accounts.build(account: account)
        link.allocated_amount = allocations[account.id] if allocations.key?(account.id) || link.new_record?
      end
    end

    def goal_json(goal)
      {
        id: goal.id, name: goal.name, color: goal.color, notes: goal.notes, currency: goal.currency,
        state: goal.state, status: goal.display_status,
        target_amount: goal.target_amount.to_f, target_date: goal.target_date,
        saved: goal.progress_amount.to_f, remaining: goal.remaining_amount.to_f, percent: goal.progress_percent,
        monthly_needed: goal.monthly_target_amount&.to_f, monthly_pace: goal.pace.to_f,
        accounts: goal.goal_accounts.map { |link| { id: link.account_id, name: link.account.name, allocated: link.allocated_amount&.to_f } }
      }
    end
end
