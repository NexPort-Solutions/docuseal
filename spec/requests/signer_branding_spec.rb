# frozen_string_literal: true

RSpec.describe 'Signer branding' do
  let(:division) { create(:account, name: 'NexPort Solutions IT') }
  let(:author) { create(:user, account: division) }
  let(:template) { create(:template, account: division, author:, name: 'Test document', shared_link: true) }

  before { stub_const('Docuseal::PRODUCT_NAME', 'AST IT') }

  it 'shows the template division on the shared signer entry and keeps the deployment attribution' do
    # Arrange
    path = start_form_path(template.slug)

    # Initial Assert
    expect(template.account.branded_name).to eq('NexPort Solutions IT')
    expect(template).to be_shared_link

    # Act
    get path

    # Assert
    expect(response).to have_http_status(:ok)
    document = Nokogiri::HTML(response.body)
    expect(document.at_css('h1').text.strip).to eq('NexPort Solutions IT')
    expect(document.title.strip).to eq('Test document | NexPort Solutions IT')
    expect(document.at_css("a[href='#{Docuseal::PRODUCT_URL}/start']").text.strip).to eq('AST IT')
  end

  it 'shows the signing division even in a session with another selected account' do
    # Arrange
    other_division = create(:account, name: 'Another division')
    staff = create(:user, account: other_division)
    submission = create(:submission, :with_submitters, template:, created_by_user: author)
    submitter = submission.submitters.sole
    sign_in(staff)

    # Initial Assert
    expect(staff.account).to eq(other_division)
    expect(submitter.account).to eq(division)

    # Act
    get submit_form_path(submitter.slug)

    # Assert
    expect(response).to have_http_status(:ok)
    document = Nokogiri::HTML(response.body)
    expect(document.css('a[href="/"]').map { |link| link.text.strip }).to include('NexPort Solutions IT')
    expect(document.title.strip).to eq('Test document | NexPort Solutions IT')
    expect(document.at_css("a[href='#{Docuseal::PRODUCT_URL}/start']").text.strip).to eq('AST IT')
  end

  it 'shows the signing division on the completed form and keeps the deployment attribution' do
    # Arrange
    submission = create(:submission, :with_submitters, template:, created_by_user: author)
    submitter = submission.submitters.sole
    submitter.update!(completed_at: Time.current)

    # Initial Assert
    expect(submitter).to be_completed_at
    expect(submitter.account).to eq(division)

    # Act
    get submit_form_completed_path(submitter.slug)

    # Assert
    expect(response).to have_http_status(:ok)
    document = Nokogiri::HTML(response.body)
    expect(document.at_css('h1').text.strip).to eq('NexPort Solutions IT')
    expect(document.at_css("a[href='#{Docuseal::PRODUCT_URL}/start']").text.strip).to eq('AST IT')
  end
end
