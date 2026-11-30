# frozen_string_literal: true

RSpec.describe 'Upstream hardening authorization' do
  describe 'POST /templates/:template_id/submissions' do
    it 'lets a submission manager send while preserving template email defaults' do
      # Arrange
      account = create(:account)
      author = create(:user, account:)
      manager = create(:user, account:)
      manager.account_access_for(account).update!(role: AccountAccess::CONTRIBUTOR_ROLE)
      template = create(:template, account:, author:, attachment_count: 0)
      create(
        :content_access,
        user: manager,
        securable: template,
        template_permission: ContentAccess::VIEWER_PERMISSION,
        submission_permission: ContentAccess::ADMIN_PERMISSION
      )
      sign_in(manager)

      # Initial Assert
      expect(Ability.new(manager, current_account: account).can?(:update, template)).to be(false)
      expect(Ability.new(manager, current_account: account).can?(:create, template)).to be(true)
      expect(template.preferences['request_email_subject']).to be_nil

      # Act
      post template_submissions_path(template), params: {
        emails: 'signer@example.com',
        send_email: '0',
        save_message: '1',
        subject: 'Protected default',
        body: 'This must not become a template default.'
      }

      # Assert
      expect(response).to redirect_to(template_path(template))
      expect(Submission.where(template:)).to exist
      expect(template.reload.preferences['request_email_subject']).to be_nil
      expect(template.preferences['request_email_body']).to be_nil
    end
  end

  describe 'POST /mfa_setup' do
    it 'stops an exhausted MFA attempt before OTP validation' do
      # Arrange
      user = create(:user)
      sign_in(user)
      allow(RateLimit).to receive(:call).and_raise(RateLimit::LimitApproached)

      # Initial Assert
      expect(user.otp_required_for_login).to be(false)

      # Act
      post mfa_setup_path, params: { otp_attempt: '000000' }, headers: { 'Referer' => profile_path }

      # Assert
      expect(response).to have_http_status(:too_many_requests)
      expect(URI.parse(response.headers['Location']).path).to eq(profile_path)
      expect(RateLimit).to have_received(:call).with("mfa-setup-otp-#{user.id}", limit: 5, ttl: 5.minutes,
                                                                                 enabled: true)
      expect(user.reload.otp_required_for_login).to be(false)
    end
  end

  describe 'POST /start_form_email_2fa_send' do
    it 'does not send a code when shared-link 2FA is disabled' do
      # Arrange
      account = create(:account)
      author = create(:user, account:)
      template = create(:template, account:, author:, attachment_count: 0)
      template.update!(preferences: template.preferences.merge('shared_link_2fa' => false))
      allow(Submitters).to receive(:send_shared_link_email_verification_code)

      # Initial Assert
      expect(template.archived_at).to be_nil
      expect(template.preferences['shared_link_2fa']).to be(false)

      # Act
      post '/start_form_email_2fa_send', params: {
        slug: template.slug,
        submitter: { email: 'signer@example.com', name: 'Signer' }
      }

      # Assert
      expect(response).to redirect_to(start_form_path(template.slug))
      expect(Submitters).not_to have_received(:send_shared_link_email_verification_code)
    end

    it 'sends a code for an active shared-link form with shared-link 2FA enabled' do
      # Arrange
      account = create(:account)
      author = create(:user, account:)
      template = create(:template, account:, author:, attachment_count: 0, shared_link: true)
      template.update!(preferences: template.preferences.merge('shared_link_2fa' => true))
      allow(Submitters).to receive(:send_shared_link_email_verification_code)

      # Initial Assert
      expect(template.shared_link?).to be(true)
      expect(template.preferences['shared_link_2fa']).to be(true)

      # Act
      post '/start_form_email_2fa_send', params: {
        slug: template.slug,
        submitter: { email: 'signer@example.com', name: 'Signer' }
      }

      # Assert
      expect(response).to have_http_status(:found)
      expect(URI.parse(response.location).path).to eq(start_form_path(template.slug))
      expect(Submitters).to have_received(:send_shared_link_email_verification_code).once
    end
  end

  describe 'dangerous attachment normalization' do
    it 'rejects a dangerous MIME type before creating a base64 blob' do
      # Arrange
      account = create(:account)
      mime_type = 'application/x-msdownload'

      # Initial Assert
      expect(Marcel::TYPE_EXTS[mime_type]).to include('dll')

      # Act
      action = lambda do
        Submitters::NormalizeValues.send(
          :find_or_create_blob_from_base64,
          account,
          "MZ#{SecureRandom.hex(32)}",
          'signature',
          mime_type:
        )
      end

      # Assert
      expect(&action).to raise_error(Submitters::NormalizeValues::InvalidDefaultValue,
                                     "File type '.dll' is not allowed.")
    end

    it 'rejects a dangerous URL extension before downloading it' do
      # Arrange
      account = create(:account)
      url = 'https://files.example.test/signature.PS1'

      # Initial Assert
      expect(Submitters::DANGEROUS_EXTENSIONS).to include('ps1')

      # Act
      action = lambda do
        Submitters::NormalizeValues.send(:find_or_create_blob_from_url, account, url)
      end

      # Assert
      expect(&action).to raise_error(Submitters::NormalizeValues::InvalidDefaultValue,
                                     "File type '.ps1' is not allowed.")
    end
  end

  describe 'profile signature and initials uploads' do
    it 'rejects a dangerous signature upload before creating an attachment' do
      # Arrange
      user = create(:user)
      file = Rack::Test::UploadedFile.new(
        Rails.root.join('spec/fixtures/sample-image.png').to_s,
        'image/png',
        true,
        original_filename: 'payload.PS1'
      )
      sign_in(user)
      attachment_count = ActiveStorage::Attachment.count

      # Initial Assert
      expect(Submitters::DANGEROUS_EXTENSIONS).to include('ps1')

      # Act
      action = -> { put user_signature_path, params: { file: } }

      # Assert
      expect(&action).to raise_error(Submitters::MaliciousFileExtension, "File type '.ps1' is not allowed.")
      expect(ActiveStorage::Attachment.count).to eq(attachment_count)
    end

    it 'rejects a dangerous initials upload before creating an attachment' do
      # Arrange
      user = create(:user)
      file = Rack::Test::UploadedFile.new(
        Rails.root.join('spec/fixtures/sample-image.png').to_s,
        'image/png',
        true,
        original_filename: 'payload.PS1'
      )
      sign_in(user)
      attachment_count = ActiveStorage::Attachment.count

      # Initial Assert
      expect(Submitters::DANGEROUS_EXTENSIONS).to include('ps1')

      # Act
      action = -> { put user_initials_path, params: { file: } }

      # Assert
      expect(&action).to raise_error(Submitters::MaliciousFileExtension, "File type '.ps1' is not allowed.")
      expect(ActiveStorage::Attachment.count).to eq(attachment_count)
    end

    it 'accepts a normal image upload for a signature' do
      # Arrange
      user = create(:user)
      signature = Rack::Test::UploadedFile.new(Rails.root.join('spec/fixtures/sample-image.png').to_s, 'image/png',
                                               true)
      sign_in(user)

      # Initial Assert
      expect(user.signature).not_to be_attached

      # Act
      put user_signature_path, params: { file: signature }

      # Assert
      expect(response).to redirect_to(profile_path)
      expect(user.reload.signature).to be_attached
      expect(user.signature.blob.filename.to_s).to eq('sample-image.png')
    end

    it 'accepts a normal image upload for initials' do
      # Arrange
      user = create(:user)
      initials = Rack::Test::UploadedFile.new(Rails.root.join('spec/fixtures/sample-image.png').to_s, 'image/png', true)
      sign_in(user)

      # Initial Assert
      expect(user.user_configs.find_by(key: UserConfig::INITIALS_KEY)).to be_nil

      # Act
      put user_initials_path, params: { file: initials }

      # Assert
      expect(response).to redirect_to(profile_path)
      initials = UserConfigs.load_initials(user.reload)
      expect(initials).to be_present
      expect(initials.blob.filename.to_s).to eq('sample-image.png')
    end

    it 'preserves normal image and PDF types during base64 normalization' do
      # Arrange
      account = create(:account)
      image = Rails.root.join('spec/fixtures/sample-image.png').binread
      pdf = Rails.root.join('spec/fixtures/sample-document.pdf').binread

      # Initial Assert
      expect(Marcel::MimeType.for(image)).to start_with('image/')
      expect(Marcel::MimeType.for(pdf)).to eq('application/pdf')

      # Act
      image_blob = Submitters::NormalizeValues.send(:find_or_create_blob_from_base64, account, image, 'signature')
      pdf_blob = Submitters::NormalizeValues.send(:find_or_create_blob_from_base64, account, pdf, 'file')

      # Assert
      expect(image_blob.filename.extension.to_s).to eq('png')
      expect(pdf_blob.filename.extension.to_s).to eq('pdf')
    end
  end
end
