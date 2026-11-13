# Receives pages from the iPhone app's Amazon browser. The app posts from inside
# the signed-in web view, so the session cookie and CSRF token authenticate it.
class Amazon::CapturesController < ApplicationController
  MAX_HTML_BYTES = 8.megabytes

  def create
    html = params.require(:html).to_s
    return head :content_too_large if html.bytesize > MAX_HTML_BYTES

    account = Current.family.amazon_accounts.find_or_create_by!(name: params.require(:account).to_s.strip.first(60))
    capture = account.ingest(url: params.require(:url).to_s, html: html)

    render json: {
      kind: capture.kind,
      found: capture.records_found,
      new: capture.records_new,
      error: capture.parse_error
    }
  end
end
