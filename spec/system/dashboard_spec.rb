# frozen_string_literal: true

RSpec.describe 'Dashboard Page' do
  let!(:account) { create(:account) }
  let!(:user) { create(:user, account:) }

  before do
    sign_in(user)
  end

  context 'when are no templates' do
    it 'shows empty state' do
      visit root_path

      expect(page).to have_css('#templates_create_button', text: 'CREATE')
      find('#templates_create_button').click
      expect(page).to have_link('New Template', href: new_template_path)
    end
  end

  context 'when there are templates' do
    let!(:authors) { create_list(:user, 5, account:) }
    let!(:templates) { authors.map { |author| create(:template, account:, author:) } }
    let!(:other_template) { create(:template, account: create(:user).account, name: 'Other account only template') }

    before do
      visit root_path
    end

    it 'shows the list of templates' do
      templates.each do |template|
        expect(page).to have_content(template.name)
        expect(page).to have_content(template.author.full_name)
      end

      expect(page).to have_content('Templates')
      expect(page).to have_no_content(other_template.name)
      expect(page).to have_css('#templates_create_button', text: 'CREATE')
    end

    it 'initializes the template creation process' do
      find('#templates_create_button').click
      click_link 'New Template', href: new_template_path

      within('#modal') do
        fill_in 'template[name]', with: 'New Template'
        template_count = Template.count
        click_button 'Create'

        created_template = Template.order(:id).last
        expect(page).to have_current_path(edit_template_path(created_template), ignore_query: true)
        expect(Template.count).to eq(template_count + 1)
      end
    end

    it 'searches be submitter email' do
      submission = create(:submission, :with_submitters, template: templates[0])
      submitter = submission.submitters.first

      SearchEntries.reindex_all

      visit root_path(q: submitter.email)

      expect(page).to have_content('Templates not Found')
      expect(page).to have_content('Submissions')
      expect(page).to have_content(submitter.name)
    end
  end
end
