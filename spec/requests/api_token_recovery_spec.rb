# frozen_string_literal: true

RSpec.describe 'REST API token recovery' do
  let(:user) { create(:user) }

  def incompatible_token
    record = user.access_token
    value = record.token
    provider = ActiveRecord::Encryption::KeyProvider.new(ActiveRecord::Encryption::Key.new(SecureRandom.random_bytes(32)))

    ActiveRecord::Encryption.with_encryption_context(key_provider: provider) do
      record.update_columns(token: value)
    end

    record.reload
  end

  def stored_token(record)
    record.reload.ciphertext_for(:token)
  end

  it 'renders a masked token when the user first opens API settings' do
    # Arrange
    sign_in(user)

    # Initial Assert
    expect(AccessToken.exists?(user:)).to be(false)

    # Act
    get settings_api_index_path

    # Assert
    expect(response).to have_http_status(:ok)
    token = user.access_token.reload.token
    expect(Nokogiri::HTML(response.body).at_css('#api_key')['value']).to eq(token.first(5) + ('*' * 38))
    expect(response.body).not_to include(token)
  end

  it 'offers explicit recovery without changing an unreadable stored token' do
    # Arrange
    record = incompatible_token
    ciphertext = stored_token(record)
    digest = record.sha256
    sign_in(user)

    # Initial Assert
    expect { record.token }.to raise_error(ActiveRecord::Encryption::Errors::Decryption)

    # Act
    get settings_api_index_path

    # Assert
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('The saved API token cannot be displayed', 'Rotate')
    expect(response.body).not_to include(ciphertext)
    expect(Nokogiri::HTML(response.body).at_css('#api_key')).to be_nil
    expect(record.reload.sha256).to eq(digest)
    expect(stored_token(record)).to eq(ciphertext)
  end

  it 'refuses to reveal an unreadable token after password verification' do
    # Arrange
    record = incompatible_token
    sign_in(user)

    # Initial Assert
    expect(record.readable_token).to be_nil
    expect(user.valid_password?('password')).to be(true)

    # Act
    post settings_reveal_access_token_path, params: { password: 'password' },
                                            headers: { 'Accept' => 'text/vnd.turbo-stream.html' }

    # Assert
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include('The saved API token cannot be displayed')
  end

  it 'replaces an unreadable token through explicit rotation' do
    # Arrange
    record = incompatible_token
    previous_digest = record.sha256
    other_token = create(:user).access_token
    other_digest = other_token.sha256
    sign_in(user)

    # Initial Assert
    expect(record.readable_token).to be_nil
    expect(AccessToken.exists?(sha256: previous_digest)).to be(true)

    # Act
    post settings_api_index_path

    # Assert
    expect(response).to redirect_to(settings_api_index_path)
    expect(AccessToken.exists?(sha256: previous_digest)).to be(false)
    expect(record.reload.sha256).to eq(Digest::SHA256.hexdigest(record.token))
    expect(other_token.reload.sha256).to eq(other_digest)
  end
end
