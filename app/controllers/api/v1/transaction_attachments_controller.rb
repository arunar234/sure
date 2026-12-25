# frozen_string_literal: true

# Receipts on a transaction: photos and PDFs.
#   POST   /api/v1/transactions/:transaction_id/attachments      multipart "file"
#   GET    /api/v1/transactions/:transaction_id/attachments/:id  the file (?thumbnail=1 for a small one)
#   DELETE /api/v1/transactions/:transaction_id/attachments/:id
class Api::V1::TransactionAttachmentsController < Api::V1::BaseController
  include Api::V1::TransactionLookup

  before_action -> { authorize_scope!(:read) }, only: :show
  before_action -> { authorize_scope!(:write) }, only: %i[create destroy]
  before_action :set_transaction
  before_action :require_write_permission, only: %i[create destroy]

  def create
    file = params[:file]
    return render_validation_error("Choose a photo or PDF") unless file.respond_to?(:original_filename)
    return render_validation_error("The file is over 10 MB") if file.size > Transaction::MAX_ATTACHMENT_SIZE

    # What the file is, not what the upload says it is.
    type = Marcel::MimeType.for(file.tempfile, name: file.original_filename)
    return render_validation_error("Only photos and PDFs can be attached") unless type.in?(Transaction::ALLOWED_CONTENT_TYPES)

    @transaction.with_lock do
      return render_validation_error("A transaction can have #{Transaction::MAX_ATTACHMENTS_PER_TRANSACTION} files") if @transaction.attachments.count >= Transaction::MAX_ATTACHMENTS_PER_TRANSACTION

      @transaction.attachments.attach(io: file.tempfile, filename: file.original_filename, content_type: type)
    end
    render json: self.class.json_for(@transaction.reload.attachments.max_by(&:created_at)), status: :created
  end

  def show
    attachment = @transaction.attachments.find(params[:id])
    source = params[:thumbnail] == "1" && attachment.variable? ? attachment.variant(resize_to_limit: [ 400, 400 ]).processed : attachment
    response.headers["Cache-Control"] = "private, max-age=86400"
    response.headers["X-Content-Type-Options"] = "nosniff"
    send_data source.download, type: attachment.content_type, disposition: "inline", filename: attachment.filename.to_s
  end

  def destroy
    @transaction.attachments.find(params[:id]).purge
    head :no_content
  end

  def self.json_for(attachment)
    { id: attachment.id, filename: attachment.filename.to_s, content_type: attachment.content_type, size: attachment.byte_size, created_at: attachment.created_at }
  end

  private
    def set_transaction
      load_accessible_transaction(params[:transaction_id])
    end

    def require_write_permission
      return if performed? || @entry.account.permission_for(current_resource_owner).in?([ :owner, :full_control, :read_write ])

      render json: { error: "forbidden", message: "You do not have write access to this account" }, status: :forbidden
    end
end
