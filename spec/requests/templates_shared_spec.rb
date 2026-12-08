# frozen_string_literal: true

RSpec.describe 'Shared template search', type: :request do
  let(:owner) { create(:account, :with_teams) }
  let(:recipient) { owner.linked_accounts.first }
  let(:author) { create(:user, account: owner) }
  let(:viewer) { create(:user, account: recipient) }

  before do
    viewer.account_accesses.find_by!(account: recipient).update!(role: AccountAccess::VIEWER_ROLE)
    sign_in(viewer)
  end

  pages = [1, 2]
  [false, true].each do |fulltext|
    pages.each do |page|
      it "returns page #{page} of the matching shares with #{fulltext ? 'full-text' : 'plain'} search" do
        # Arrange
        allow(Docuseal).to receive(:fulltext_search?).and_return(fulltext)
        templates = Array.new(13) { |index| share("Orchid template #{index}") }
        share('Different template')
        share('Orchid archived', archived_at: 1.day.ago)
        create(:template, name: 'Orchid private', account: owner, author:, attachment_count: 0)
        share('Orchid other team', account: owner.linked_accounts.last)
        unrelated_author = create(:user)
        unrelated = create(:template, name: 'Orchid unrelated', account: unrelated_author.account,
                                      author: unrelated_author, attachment_count: 0)
        unrelated.template_sharings.create!(account: recipient, ability: 'read')
        SearchEntries.reindex_all if fulltext
        expected = templates.reverse.slice((page - 1) * 12, 12)

        # Initial Assert
        expect(viewer.account_access_for(recipient).role).to eq(AccountAccess::VIEWER_ROLE)
        expect(expected.size).to eq(page == 1 ? 12 : 1)

        # Act
        get templates_shared_index_path, params: { q: 'orchid', page: }

        # Assert
        expect(response).to have_http_status(:ok)
        document = Nokogiri::HTML(response.body)
        expect(document.css('a[data-targets="dashboard-dropzone.templateCards"]').pluck('href'))
          .to eq(expected.map { |template| template_path(template) })
        if page == 1
          next_link = document.css('a').find { |link| link.text.strip == '»' }
          expect(Rack::Utils.parse_query(URI(next_link['href']).query)).to include('q' => 'orchid', 'page' => '2')
        end
      end
    end
  end

  it 'shows an archived share in the archived results' do
    # Arrange
    archived = share('Orchid archived', archived_at: 1.day.ago)
    active = share('Orchid active')

    # Initial Assert
    expect(archived).to be_archived_at
    expect(active).not_to be_archived_at

    # Act
    get templates_shared_index_path, params: { q: 'orchid', archived: 'true' }

    # Assert
    expect(response).to have_http_status(:ok)
    document = Nokogiri::HTML(response.body)
    expect(document.css('a[data-targets="dashboard-dropzone.templateCards"]').pluck('href'))
      .to eq([template_path(archived)])
  end

  it 'opens an explicitly shared template without exposing its source submissions' do
    # Arrange
    template = share('Orchid shared')
    submission = create(:submission, :with_submitters, template:, created_by_user: author)

    # Initial Assert
    expect(template.account_id).not_to eq(recipient.id)
    expect(submission.account_id).to eq(owner.id)

    # Act
    get template_path(template)

    # Assert
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(template.name)
    expect(response.body).not_to include(submission.submitters.first.email)
  end

  it 'keeps an unshared template from the linked owner inaccessible' do
    # Arrange
    template = create(:template, account: owner, author:, attachment_count: 0)

    # Initial Assert
    expect(template.template_sharings).to be_empty

    # Act
    get template_path(template)

    # Assert
    expect(response).to redirect_to(root_path)
  end

  it 'honors a source-account denial for someone who belongs to both accounts' do
    # Arrange
    template = share('Orchid restricted')
    viewer.account_accesses.create!(account: owner, role: AccountAccess::VIEWER_ROLE)
    create(:content_access, user: viewer, securable: template, template_permission: ContentAccess::NO_ACCESS_PERMISSION)

    # Initial Assert
    expect(viewer.account_access_for(owner).role).to eq(AccountAccess::VIEWER_ROLE)
    expect(template.template_sharings.exists?(account: recipient)).to be(true)

    # Act
    get templates_shared_index_path, params: { q: 'orchid' }

    # Assert
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(template.name)
  end

  it 'keeps edits to an explicitly shared template outside the recipient account' do
    # Arrange
    template = share('Orchid shared')
    viewer.account_access_for(recipient).update!(role: AccountAccess::ACCOUNT_ADMIN_ROLE)

    # Initial Assert
    expect(viewer).to be_account_admin_for(recipient)
    expect(template.name).to eq('Orchid shared')

    # Act
    put template_path(template), params: { template: { name: 'This edit must be denied' } }

    # Assert
    expect(response).to redirect_to(root_path)
    expect(template.reload.name).to eq('Orchid shared')
  end

  def share(name, account: recipient, **attributes)
    template = create(:template, name:, account: owner, author:, attachment_count: 0, **attributes)
    template.template_sharings.create!(account:, ability: 'read')
    template
  end
end
