# frozen_string_literal: true

# A code is redeemed only with the return address it was handed out for
# (SEC-AUTHN-03). The digest, not the address: a client with no recorded
# address accepts one of any length. A row with the empty default never
# redeems: no digest is empty.
class AddRedirectUriDigestToOauthCode < ActiveRecord::Migration[8.1]
  def change
    add_column :oauth_code, :redirect_uri_digest, :string, limit: 64, default: "", null: false, after: :code_digest
  end
end
