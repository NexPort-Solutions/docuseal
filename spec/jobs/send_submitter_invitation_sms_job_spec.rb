# frozen_string_literal: true

RSpec.describe SendSubmitterInvitationSmsJob do
  let(:account) { create(:account) }
  let(:author) { create(:user, account:) }
  let(:template) { create(:template, account:, author:, only_field_types: %w[signature]) }
  let(:submitter) { create(:submission, :with_submitters, template:, created_by_user: author).submitters.sole }
  let(:phone) { '+12025550101' }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('DOCUSEAL_SMS_PROVIDER').and_return('simulated')
    allow(Accounts).to receive(:can_send_emails?).and_return(true)
    create(:account_config, account:, key: AccountConfig::SMS_INVITATIONS_KEY, value: true)
    submitter.update!(phone:, preferences: { 'sms_invitation' => SmsInvitations.consent(phone, author) })
  end

  it 'leaves an already delivered invitation email alone when the simulator fails' do
    # Arrange
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('DOCUSEAL_SMS_SIMULATED_OUTCOME', 'simulated').and_return('failed')
    Submitters.send_signature_requests([submitter])
    SendSubmitterInvitationEmailJob.drain
    delivery = submitter.sms_invitation_deliveries.sole

    # Initial Assert
    expect(delivery.email_status).to eq('sent')
    expect(submitter.submission_events.where(event_type: 'send_email').count).to eq(1)
    expect(SendSubmitterInvitationEmailJob.jobs).to be_empty

    # Act
    described_class.drain

    # Assert
    expect(delivery.reload.status).to eq('failed')
    expect(delivery.email_status).to eq('sent')
    expect(SendSubmitterInvitationEmailJob.jobs).to be_empty
    expect(submitter.submission_events.where(event_type: 'send_email').count).to eq(1)
  end

  it 'retries just the failed SMS and uses the original signer URL' do
    # Arrange
    Submitters.send_signature_requests([submitter])
    SendSubmitterInvitationEmailJob.drain
    delivery = submitter.sms_invitation_deliveries.sole
    delivery.update!(status: 'failed')
    described_class.clear
    allow(SmsInvitations::SimulatedAcs).to receive(:deliver).and_call_original

    # Initial Assert
    expect(delivery.email_status).to eq('sent')
    expect(SendSubmitterInvitationEmailJob.jobs).to be_empty

    # Act
    SmsInvitations.retry_failed_sms(delivery)
    described_class.drain

    # Assert
    expect(submitter.sms_invitation_deliveries.latest_first.first).to have_attributes(attempt: 2, status: 'simulated',
                                                                                      email_status: nil)
    expect(SmsInvitations::SimulatedAcs).to have_received(:deliver).once.with(
      recipient: phone, message: include("/s/#{submitter.slug}")
    )
    expect(SendSubmitterInvitationEmailJob.jobs).to be_empty
    expect(submitter.submission_events.where(event_type: 'send_email').count).to eq(1)
  end

  it 'keeps the original email queued when SMS fails before email runs' do
    # Arrange
    allow(SmsInvitations::SimulatedAcs).to receive(:deliver).and_return('failed')
    Submitters.send_signature_requests([submitter])
    delivery = submitter.sms_invitation_deliveries.sole
    email_job = SendSubmitterInvitationEmailJob.jobs.sole

    # Initial Assert
    expect(delivery).to have_attributes(status: 'queued', email_status: 'queued')

    # Act
    described_class.drain

    # Assert
    expect(delivery.reload).to have_attributes(status: 'failed', email_status: 'queued')
    expect(SendSubmitterInvitationEmailJob.jobs).to eq([email_job])
  end

  it 'skips an invalid phone without disturbing the queued email' do
    # Arrange
    submitter.update!(phone: '202-555-0101')
    Submitters.send_signature_requests([submitter])
    delivery = submitter.sms_invitation_deliveries.sole

    # Initial Assert
    expect(SendSubmitterInvitationEmailJob.jobs.size).to eq(1)
    expect(delivery.status).to eq('queued')

    # Act
    described_class.drain

    # Assert
    expect(delivery.reload).to have_attributes(status: 'skipped', reason: 'invalid_phone')
    expect(SendSubmitterInvitationEmailJob.jobs.size).to eq(1)
  end

  it 'skips an attempt if the recipient phone changes after consent' do
    # Arrange
    Submitters.send_signature_requests([submitter])
    delivery = submitter.sms_invitation_deliveries.sole
    submitter.update!(phone: '+12025550102')
    allow(SmsInvitations::SimulatedAcs).to receive(:deliver)

    # Initial Assert
    expect(delivery.status).to eq('queued')

    # Act
    described_class.drain

    # Assert
    expect(delivery.reload).to have_attributes(status: 'skipped', reason: 'phone_changed')
    expect(SmsInvitations::SimulatedAcs).not_to have_received(:deliver)
    expect(SendSubmitterInvitationEmailJob.jobs.size).to eq(1)
  end

  it 'ignores a duplicate queued job for the same SMS attempt' do
    # Arrange
    Submitters.send_signature_requests([submitter])
    delivery = submitter.sms_invitation_deliveries.sole
    described_class.perform_async(delivery.id)
    allow(SmsInvitations::SimulatedAcs).to receive(:deliver).and_call_original

    # Initial Assert
    expect(described_class.jobs.size).to eq(2)

    # Act
    described_class.drain

    # Assert
    expect(delivery.reload.status).to eq('simulated')
    expect(SmsInvitations::SimulatedAcs).to have_received(:deliver).once
  end

  it 'skips a queued attempt in a production Rails environment even with the simulator configured' do
    # Arrange
    Submitters.send_signature_requests([submitter])
    delivery = submitter.sms_invitation_deliveries.sole
    allow(Rails).to receive(:env).and_return(ActiveSupport::EnvironmentInquirer.new('production'))

    # Initial Assert
    expect(SmsInvitations.simulator_enabled?).to be(false)
    expect(delivery.status).to eq('queued')

    # Act
    described_class.drain

    # Assert
    expect(delivery.reload).to have_attributes(status: 'skipped', reason: 'disabled')
    expect(SendSubmitterInvitationEmailJob.jobs.size).to eq(1)
  end
end
