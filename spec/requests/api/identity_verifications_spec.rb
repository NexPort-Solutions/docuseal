# frozen_string_literal: true

describe 'Sandbox identity signing' do
  let(:account) { create(:account) }
  let(:author) { create(:user, account:) }
  let(:field_uuid) { SecureRandom.uuid }
  let(:template) do
    create(:template, account:, author:, only_field_types: %w[text]).tap do |record|
      record.update!(fields: record.fields + [
        { 'type' => 'verification', 'uuid' => field_uuid, 'name' => 'Electronic signing',
          'required' => true, 'submitter_uuid' => record.submitters.first['uuid'] }
      ])
    end
  end
  let(:submission) { create(:submission, :with_submitters, template:, created_by_user: author) }
  let(:submitter) do
    submission.submitters.first.tap do |record|
      record.update!(email: 'synthetic@example.test', values: { template.fields.first['uuid'] => 'Synthetic Signer' })
    end
  end
  let(:identity_params) { { submitter_slug: submitter.slug, field_uuid: } }
  let(:document_id) { 'synthetic-provider-document-0123456' }

  before do
    allow(EidEasySandbox).to receive(:enabled_for?).with(submission).and_return(true)
    allow(EidEasySandbox).to receive(:signing_url).with(document_id)
                                                .and_return('https://test.eideasy.com/sign_contract_external')
  end

  it 'keeps provider preparation separate from completion and reuses the same draft' do
    allow(EidEasySandbox).to receive(:prepare).and_return(document_id)
    expect(QualifiedSigningSession.where(submitter:)).to be_empty
    expect(submitter.completed_at).to be_nil

    2.times { put api_identity_verification_path(field_uuid), params: identity_params, as: :json }

    expect(response).to have_http_status(:ok)
    expect(EidEasySandbox).to have_received(:prepare).once.with(start_with('%PDF-'))
    expect(QualifiedSigningSession.find_by!(submitter:).provider_document_id).to eq(document_id)
    expect(submitter.reload.completed_at).to be_nil
  end

  it 'requires the existing signer second factor before preparing a document' do
    submitter.update!(preferences: { 'require_email_2fa' => true })
    expect(submitter.preferences['require_email_2fa']).to be(true)
    allow(EidEasySandbox).to receive(:prepare)

    put api_identity_verification_path(field_uuid), params: identity_params, as: :json

    expect(response).to have_http_status(:not_found)
    expect(EidEasySandbox).not_to have_received(:prepare)
    expect(QualifiedSigningSession.where(submitter:)).to be_empty
  end

  it 'keeps the form open when the saved draft changes after preparation' do
    allow(EidEasySandbox).to receive(:prepare).and_return(document_id)
    put api_identity_verification_path(field_uuid), params: identity_params, as: :json
    expect(response).to have_http_status(:ok)
    submitter.update!(values: { template.fields.first['uuid'] => 'Changed value' })
    allow(EidEasySandbox).to receive(:download)

    post api_identity_verification_index_path, params: identity_params, as: :json

    expect(response).to have_http_status(:unprocessable_content)
    expect(EidEasySandbox).not_to have_received(:download)
    expect(submitter.reload.completed_at).to be_nil
    expect(submitter.documents).to be_empty
  end

  it 'lets the signer retry a provider session that has not been signed' do
    allow(EidEasySandbox).to receive(:prepare).and_return(document_id)
    put api_identity_verification_path(field_uuid), params: identity_params, as: :json
    expect(response).to have_http_status(:ok)
    allow(EidEasySandbox).to receive(:download).with(document_id).and_raise(EidEasySandbox::NotSigned)

    post api_identity_verification_index_path, params: identity_params, as: :json

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body['error']).to include('Finish signing')
    expect(submitter.reload.completed_at).to be_nil
    expect(QualifiedSigningSession.where(submitter:)).to exist
  end

  it 'rejects an unsigned download and leaves the attempt retryable' do
    prepared_pdf = nil
    allow(EidEasySandbox).to receive(:prepare) do |pdf|
      prepared_pdf = pdf
      document_id
    end
    put api_identity_verification_path(field_uuid), params: identity_params, as: :json
    expect(response).to have_http_status(:ok)
    allow(EidEasySandbox).to receive(:download).with(document_id).and_return(prepared_pdf)

    post api_identity_verification_index_path, params: identity_params, as: :json

    expect(response).to have_http_status(:bad_gateway)
    expect(submitter.reload.completed_at).to be_nil
    expect(QualifiedSigningSession.where(submitter:)).to exist
  end

  it 'stores the exact signed bytes as the completed PDF' do
    prepared_pdf = nil
    allow(EidEasySandbox).to receive(:prepare) do |pdf|
      prepared_pdf = pdf
      document_id
    end
    put api_identity_verification_path(field_uuid), params: identity_params, as: :json
    expect(response).to have_http_status(:ok)
    signature = Accounts.load_signing_pkcs(account)
    document = HexaPDF::Document.new(io: StringIO.new(prepared_pdf))
    signed = StringIO.new
    document.sign(signed, certificate: signature.certificate, key: signature.key)
    expect(signed.string.start_with?(prepared_pdf)).to be(true)
    allow(EidEasySandbox).to receive(:download).with(document_id).and_return(signed.string)

    post api_identity_verification_index_path, params: identity_params, as: :json

    expect(response).to have_http_status(:ok)
    expect(submitter.reload.completed_at).to be_present
    expect(Submissions::EnsureResultGenerated.call(submitter).sole.download).to eq(signed.string)
    expect(QualifiedSigningSession.where(submitter:)).to be_empty
  end
end
