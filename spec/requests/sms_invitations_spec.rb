# frozen_string_literal: true

RSpec.describe 'SMS invitations' do
  let(:account) { create(:account) }
  let(:sender) { create(:user, account:) }
  let(:template) { create(:template, account:, author: sender, only_field_types: %w[signature]) }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('DOCUSEAL_SMS_PROVIDER').and_return('simulated')
    allow(Accounts).to receive(:can_send_emails?).and_return(true)
    create(:account_config, account:, key: AccountConfig::SMS_INVITATIONS_KEY, value: true)
    sign_in(sender)
  end

  it 'queues email by default when the detailed invitation has a phone but no consent' do
    # Arrange
    attributes = { uuid: template.submitters.first.fetch('uuid'), email: 'signer@example.test', phone: '+12025550101' }

    # Initial Assert
    expect(SendSubmitterInvitationEmailJob.jobs).to be_empty

    # Act
    post template_submissions_path(template),
         params: { send_email: '1', submission: { '1' => { submitters: [attributes] } } }

    # Assert
    expect(response).to redirect_to(template_path(template))
    expect(SendSubmitterInvitationEmailJob.jobs.size).to eq(1)
    expect(SendSubmitterInvitationSmsJob.jobs).to be_empty
  end

  it 'queues both channels through the existing invitation form and shows each status' do
    # Arrange
    attributes = { uuid: template.submitters.first.fetch('uuid'), email: 'signer@example.test', phone: '+12025550101',
                   sms_invitation_consent: '1' }

    # Initial Assert
    expect(template.submissions).to be_empty

    # Act
    post template_submissions_path(template),
         params: { send_email: '1', submission: { '1' => { submitters: [attributes] } } }

    # Assert
    expect(response).to redirect_to(template_path(template))
    delivery = template.submissions.sole.submitters.sole.sms_invitation_deliveries.sole
    expect(delivery).to have_attributes(status: 'queued', email_status: 'queued', consented_by_id: sender.id)
    expect(SendSubmitterInvitationEmailJob.jobs.size).to eq(1)
    expect(SendSubmitterInvitationSmsJob.jobs.size).to eq(1)
    get submission_path(delivery.submitter.submission)
    expect(response.body).to include('SMS (simulated)', 'Queued')
  end

  it 'records consent and queues email and SMS for a per-recipient resend' do
    # Arrange
    submitter = create(:submission, :with_submitters, template:, created_by_user: sender).submitters.sole
    submitter.update!(phone: '+12025550101')
    request_key = SecureRandom.uuid

    # Initial Assert
    expect(submitter.sms_invitation_deliveries).to be_empty
    get submission_path(submitter.submission)
    expect(response.body).to include('Send email and simulate SMS')

    # Act
    post submitter_sms_invitation_path(submitter.slug), params: { sms_consent: '1', request_key: }

    # Assert
    expect(response).to redirect_to(submission_path(submitter.submission))
    expect(submitter.sms_invitation_deliveries.sole).to have_attributes(
      request_key:, status: 'queued', email_status: 'queued', consented_by_id: sender.id
    )
    expect(SendSubmitterInvitationEmailJob.jobs.size).to eq(1)
    expect(SendSubmitterInvitationSmsJob.jobs.size).to eq(1)
  end

  it 'creates only an SMS job when retrying a failed attempt over HTTP' do
    # Arrange
    submitter = create(:submission, :with_submitters, template:, created_by_user: sender).submitters.sole
    submitter.update!(phone: '+12025550101')
    consent = SmsInvitations.consent(submitter.phone, sender)
    failed = submitter.sms_invitation_deliveries.create!(
      request_key: SecureRandom.uuid, status: 'failed', email_status: 'sent', **consent
    )

    # Initial Assert
    expect(SendSubmitterInvitationEmailJob.jobs).to be_empty

    # Act
    post retry_submitter_sms_invitation_path(submitter.slug), params: { delivery_id: failed.id, send_email: '1' }

    # Assert
    expect(response).to redirect_to(submission_path(submitter.submission))
    expect(SendSubmitterInvitationEmailJob.jobs).to be_empty
    expect(SendSubmitterInvitationSmsJob.jobs.size).to eq(1)
    expect(submitter.sms_invitation_deliveries.latest_first.first).to have_attributes(status: 'queued', attempt: 2,
                                                                                      email_status: nil)
  end

  it 'allows a platform admin to disable the simulator for a portal in the existing settings form' do
    # Arrange
    platform_admin = create(:user, account:, role: User::PLATFORM_ADMIN_ROLE)
    sign_in(platform_admin)

    # Initial Assert
    expect(SmsInvitations.enabled?(account)).to be(true)
    get edit_admin_account_path(account)
    expect(response.body).to include('Enable simulated SMS invitations for this portal')

    # Act
    patch admin_account_path(account), params: { account: { name: account.name }, sms_invitations_enabled: '0' }

    # Assert
    expect(response).to redirect_to(admin_accounts_path)
    expect(SmsInvitations.enabled?(account)).to be(false)
  end

  it 'does not enable another portal or let a sender retry its invitation' do
    # Arrange
    other_account = create(:account)
    other_author = create(:user, account: other_account)
    other_template = create(:template, account: other_account, author: other_author)
    other_submission = create(:submission, :with_submitters, template: other_template, created_by_user: other_author)
    other_submitter = other_submission.submitters.sole
    other_submitter.update!(phone: '+12025550102')
    failed = other_submitter.sms_invitation_deliveries.create!(
      request_key: SecureRandom.uuid, status: 'failed', **SmsInvitations.consent(other_submitter.phone, other_author)
    )

    # Initial Assert
    expect(SmsInvitations.enabled?(other_account)).to be(false)

    # Act / Assert
    expect do
      post retry_submitter_sms_invitation_path(other_submitter.slug), params: { delivery_id: failed.id }
    end.to raise_error(ActiveRecord::RecordNotFound)

    # Assert
    expect(SendSubmitterInvitationSmsJob.jobs).to be_empty
    expect(SendSubmitterInvitationEmailJob.jobs).to be_empty
  end
end
