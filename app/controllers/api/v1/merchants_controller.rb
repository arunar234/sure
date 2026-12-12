# frozen_string_literal: true

module Api
  module V1
    class MerchantsController < BaseController
      before_action -> { authorize_scope!(:read) }, only: [ :index, :show ]
      before_action -> { authorize_scope!(:write) }, only: [ :create ]
      before_action -> { authorize_scope!(:read_write) }, only: %i[update destroy merge]
      before_action :reject_guest_writes!, only: %i[create update destroy merge]
      before_action :set_editable_merchant, only: %i[update destroy]

      def index
        family = current_resource_owner.family
        user = current_resource_owner

        family_merchant_ids = family.merchants.select(:id)
        accessible_account_ids = family.accounts.accessible_by(user).select(:id)
        provider_merchant_ids = Transaction.joins(:entry)
          .where(entries: { account_id: accessible_account_ids })
          .where.not(merchant_id: nil)
          .select(:merchant_id)

        @merchants = Merchant
          .where(id: family_merchant_ids)
          .or(Merchant.where(id: provider_merchant_ids, type: "ProviderMerchant"))
          .distinct
          .alphabetically

        render json: @merchants.map { |m| merchant_json(m) }
      rescue StandardError => e
        Rails.logger.error("API Merchants Error: #{e.message}")
        render json: { error: "Failed to fetch merchants" }, status: :internal_server_error
      end

      def show
        family = current_resource_owner.family
        user = current_resource_owner

        @merchant = family.merchants.find_by(id: params[:id]) ||
                    Merchant.joins(transactions: :entry)
                            .where(entries: { account_id: family.accounts.accessible_by(user).select(:id) })
                            .distinct
                            .find_by(id: params[:id])

        if @merchant
          render json: merchant_json(@merchant)
        else
          render json: { error: "Merchant not found" }, status: :not_found
        end
      rescue StandardError => e
        Rails.logger.error("API Merchant Show Error: #{e.message}")
        render json: { error: "Failed to fetch merchant" }, status: :internal_server_error
      end

      def create
        family = current_resource_owner.family

        unless params[:file].present?
          return render json: { error: "missing_file", message: "Please provide a CSV file." },
                        status: :unprocessable_entity
        end

        file = params[:file]

        if file.size > Import::MAX_CSV_SIZE
          return render json: {
            error: "file_too_large",
            message: "File is too large. Maximum size is #{Import::MAX_CSV_SIZE / 1.megabyte}MB."
          }, status: :unprocessable_entity
        end

        unless Import::ALLOWED_CSV_MIME_TYPES.include?(file.content_type)
          return render json: {
            error: "invalid_file_type",
            message: "Invalid file type. Please upload a CSV file."
          }, status: :unprocessable_entity
        end

        csv = Import.parse_csv_str(file.read)

        name_header = normalized_header(csv.headers, "name")
        unless name_header
          return render json: {
            error: "missing_column",
            message: "CSV must include a 'name' column."
          }, status: :unprocessable_entity
        end

        color_header = normalized_header(csv.headers, "color")
        website_url_header = normalized_header(csv.headers, "website_url", "website url", "website")

        imported = []
        skipped = []

        csv.each do |row|
          name = row[name_header].to_s.strip
          next if name.blank?

          merchant = family.merchants.find_or_initialize_by(name: name)

          if merchant.persisted?
            skipped << { name: name, reason: "already_exists" }
            next
          end

          merchant.color = row[color_header].to_s.strip.presence if color_header
          merchant.website_url = row[website_url_header].to_s.strip.presence if website_url_header

          if merchant.save
            imported << merchant
          else
            skipped << { name: name, errors: merchant.errors.full_messages }
          end
        end

        render json: {
          imported: imported.count,
          skipped: skipped.count,
          merchants: imported.map { |m| merchant_json(m) }
        }, status: :created
      rescue CSV::MalformedCSVError => e
        render json: { error: "invalid_csv", message: "CSV could not be parsed: #{e.message}" },
               status: :unprocessable_entity
      rescue StandardError => e
        Rails.logger.error("API Merchants Import Error: #{e.message}")
        render json: { error: "internal_server_error", message: "An unexpected error occurred" },
               status: :internal_server_error
      end

      # A ProviderMerchant is shared across families, so renaming it or
      # changing its website converts it to a FamilyMerchant for this family.
      def update
        attrs = merchant_params

        if @merchant.is_a?(ProviderMerchant)
          merchant = provider_merchant_customized?(attrs) ? @merchant.convert_to_family_merchant_for(current_resource_owner.family, attrs) : @merchant
          return render json: merchant_json(merchant)
        end

        if @merchant.update(attrs)
          render json: merchant_json(@merchant)
        else
          render json: { error: "unprocessable_entity", message: @merchant.errors.full_messages.join(", ") },
                 status: :unprocessable_entity
        end
      end

      # A ProviderMerchant is only unlinked from this family's transactions.
      def destroy
        if @merchant.is_a?(ProviderMerchant)
          @merchant.unlink_from_family(current_resource_owner.family)
        else
          @merchant.destroy!
        end

        head :no_content
      end

      def merge
        family = current_resource_owner.family
        candidates = editable_merchants(family)

        target = candidates.find_by(id: params[:target_id])
        return render_unprocessable("Target merchant not found") unless target

        sources = candidates.where(id: Array(params[:source_ids])).where.not(id: target.id)
        return render_unprocessable("Choose at least one merchant to merge") unless sources.any?

        merger = Merchant::Merger.new(family: family, target_merchant: target, source_merchants: sources)
        return render_unprocessable("Choose at least one merchant to merge") unless merger.merge!

        render json: { merged_count: merger.merged_count, target_id: target.id }
      rescue Merchant::Merger::UnauthorizedMerchantError => e
        render_unprocessable(e.message)
      end

      private

        def set_editable_merchant
          @merchant = editable_merchants(current_resource_owner.family).find_by(id: params[:id])
          render json: { error: "Merchant not found" }, status: :not_found unless @merchant
        end

        # Family merchants plus provider merchants on this family's transactions.
        def editable_merchants(family)
          Merchant.where(id: family.merchants.select(:id))
            .or(Merchant.where(id: family.assigned_merchants.where(type: "ProviderMerchant").select(:id)))
        end

        def merchant_params
          params.require(:merchant).permit(:name, :color, :website_url)
        end

        def provider_merchant_customized?(attrs)
          name_changed = attrs[:name].present? && attrs[:name] != @merchant.name
          website_changed = attrs.key?(:website_url) && attrs[:website_url].to_s.strip != @merchant.website_url.to_s
          name_changed || website_changed
        end

        def render_unprocessable(message)
          render json: { error: "unprocessable_entity", message: message }, status: :unprocessable_entity
        end

        def merchant_json(merchant)
          {
            id: merchant.id,
            name: merchant.name,
            type: merchant.type,
            color: merchant.color,
            website_url: merchant.website_url,
            logo_url: merchant.logo_url,
            created_at: merchant.created_at,
            updated_at: merchant.updated_at
          }
        end

        def normalized_header(headers, *candidates)
          normalized_map = headers.to_h { |h| [ normalize(h), h ] }
          candidates.each do |candidate|
            header = normalized_map[normalize(candidate)]
            return header if header.present?
          end
          nil
        end

        def normalize(str)
          str.to_s.strip.downcase.gsub(/\*/, "").gsub(/[\s_-]+/, "_")
        end
    end
  end
end
