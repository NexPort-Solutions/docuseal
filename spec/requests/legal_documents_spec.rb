# frozen_string_literal: true

RSpec.describe 'Legal documents' do
  let(:platform_admin) { create(:user, role: User::PLATFORM_ADMIN_ROLE) }

  %w[privacy_policy terms_of_use].each do |key|
    it "publishes only the selected #{key} document" do
      # Arrange
      sign_in(platform_admin)
      other_key = (LegalDocuments::KEYS - [key]).sole
      original = GlobalConfig.create!(key: other_key, value: '<p>Existing document.</p>')
      body = '<h2>Scope</h2><p><strong>Approved text.</strong></p><ol><li>First clause</li></ol>'

      # Initial Assert
      expect(GlobalConfig.exists?(key:)).to be(false)

      # Act
      patch admin_application_settings_legal_document_path(document: key), params: { legal_document: { body: } }

      # Assert
      expect(response).to redirect_to(admin_application_settings_path(anchor: key))
      expect(response).to have_http_status(:see_other)
      expect(GlobalConfig.find_by!(key:).value).to eq(body)
      expect(original.reload.value).to eq('<p>Existing document.</p>')
    end

    it "renders #{key} for a guest without an application user" do
      # Arrange
      GlobalConfig.create!(key:, value: '<h2>Scope</h2><p><a href="/sign_in">Sign in</a></p>')

      # Initial Assert
      expect(User.exists?).to be(false)

      # Act
      get public_send("#{key}_path")

      # Assert
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('<h2>Scope</h2>', '<a href="/sign_in">Sign in</a>')
    end
  end

  it 'discards attributes and links outside the legal-document allowlist before storing content' do
    # Arrange
    sign_in(platform_admin)
    body = '<p style="color: red" id="test"><em>Approved</em> <a href="//example.test">Link</a></p>'

    # Initial Assert
    expect(GlobalConfig.exists?(key: GlobalConfig::PRIVACY_POLICY_KEY)).to be(false)

    # Act
    patch admin_application_settings_legal_document_path(document: GlobalConfig::PRIVACY_POLICY_KEY),
          params: { legal_document: { body: } }

    # Assert
    expect(response).to have_http_status(:see_other)
    saved = GlobalConfig.find_by!(key: GlobalConfig::PRIVACY_POLICY_KEY)
    expect(saved.value).to eq('<p><em>Approved</em> <a>Link</a></p>')
  end

  it 'sanitizes content from an existing database row before returning it' do
    # Arrange
    record = GlobalConfig.create!(key: GlobalConfig::TERMS_OF_USE_KEY,
                                  value: '<p>Approved text.</p><img src="https://example.test/fixture.png">')

    # Initial Assert
    expect(record.value).to include('<img')

    # Act
    get terms_of_use_path

    # Assert
    document = Nokogiri::HTML(response.body).at_css('main article')
    expect(document.text.strip).to eq('Approved text.')
    expect(document.css('img')).to be_empty
  end

  it 'preserves approved text when a save contains no document text' do
    # Arrange
    sign_in(platform_admin)
    record = GlobalConfig.create!(key: GlobalConfig::TERMS_OF_USE_KEY, value: '<p>Approved text.</p>')

    # Initial Assert
    expect(LegalDocuments.text_present?(record.value)).to be(true)

    # Act
    patch admin_application_settings_legal_document_path(document: record.key),
          params: { legal_document: { body: '<p><br></p>' } }

    # Assert
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t('legal_documents.body_required'))
    expect(record.reload.value).to eq('<p>Approved text.</p>')
  end

  it 'keeps an unpublished public page reachable' do
    # Arrange
    key = GlobalConfig::PRIVACY_POLICY_KEY

    # Initial Assert
    expect(GlobalConfig.exists?(key:)).to be(false)

    # Act
    get privacy_policy_path

    # Assert
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t('legal_documents.unpublished'))
  end

  [false, true].each do |authenticated|
    it "blocks a #{authenticated ? 'division administrator' : 'guest'} from saving" do
      # Arrange
      actor = create(:user)
      sign_in(actor) if authenticated
      key = GlobalConfig::PRIVACY_POLICY_KEY

      # Initial Assert
      expect(actor).not_to be_platform_admin
      expect(GlobalConfig.exists?(key:)).to be(false)

      # Act
      patch admin_application_settings_legal_document_path(document: key),
            params: { legal_document: { body: '<p>Unapproved text.</p>' } }

      # Assert
      expect(response).to redirect_to(authenticated ? root_path : new_user_session_path)
      expect(GlobalConfig.exists?(key:)).to be(false)
    end
  end
end
