# frozen_string_literal: true

class LegalPagesController < ApplicationController
  skip_before_action :authenticate_user!, :maybe_redirect_to_setup
  skip_authorization_check

  def privacy_policy
    show_document(GlobalConfig::PRIVACY_POLICY_KEY)
  end

  def terms_of_use
    show_document(GlobalConfig::TERMS_OF_USE_KEY)
  end

  def about
    @page_title = I18n.t('legal_documents.about_product', product: Docuseal.product_name)
    @release_version = Docuseal.version
    @build_revision = Docuseal.build_revision
  end

  private

  def show_document(key)
    @page_title = I18n.t("legal_documents.#{key}")
    @document_body = LegalDocuments.fetch(key)

    render :show
  end

  def branding_account
    current_account
  end
end
