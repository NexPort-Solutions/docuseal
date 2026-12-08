# frozen_string_literal: true

RSpec.describe 'Legal navigation' do
  let(:footer_links) { [privacy_policy_path, terms_of_use_path, about_path] }

  it 'links to the legal pages and About from sign-in' do
    # Arrange
    create(:user)

    # Initial Assert
    expect(User.exists?).to be(true)

    # Act
    get new_user_session_path

    # Assert
    footer = Nokogiri::HTML(response.body).at_css('footer nav')
    expect(response).to have_http_status(:ok)
    expect(footer.css('a').pluck('href')).to eq(footer_links)
  end

  it 'links to the legal pages and About from the signed-in home page' do
    # Arrange
    user = create(:user)
    sign_in(user)

    # Initial Assert
    expect(user.account).to be_persisted

    # Act
    get account_home_path

    # Assert
    footer = Nokogiri::HTML(response.body).at_css('footer nav')
    expect(response).to have_http_status(:ok)
    expect(footer.css('a').pluck('href')).to eq(footer_links)
  end

  it 'shows the running release and build revision for guests' do
    # Arrange
    allow(Docuseal).to receive_messages(version: '3.2.4', build_revision: 'e7d971383aa1faf4b20424dc3c9ef3ca63812724')

    # Initial Assert
    expect(User.exists?).to be(false)

    # Act
    get about_path

    # Assert
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).css('main dd').map(&:text)).to eq(%w[3.2.4 e7d97138])
  end

  it 'opens legal links in a new tab from the template editor' do
    # Arrange
    author = create(:user)
    template = create(:template, account: author.account, author:)
    sign_in(author)

    # Initial Assert
    expect(template.author).to eq(author)

    # Act
    get edit_template_path(template)

    # Assert
    expect(response).to have_http_status(:ok)
    links = Nokogiri::HTML(response.body).css('footer a[target="_blank"]')
    expect(links.pluck('href')).to eq(footer_links)
  end

  it 'links to the legal pages and About from submission details' do
    # Arrange
    author = create(:user)
    template = create(:template, account: author.account, author:)
    submission = create(:submission, :with_submitters, template:, created_by_user: author)
    sign_in(author)

    # Initial Assert
    expect(submission.account).to eq(author.account)

    # Act
    get submission_path(submission)

    # Assert
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).css('footer a').pluck('href')).to eq(footer_links)
  end
end
