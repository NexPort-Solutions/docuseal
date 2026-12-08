# frozen_string_literal: true

RSpec.describe 'Legal footer during signing', :js do
  it 'opens the footer destinations by keyboard and keeps the signing fields' do
    # Arrange
    author = create(:user)
    template = create(:template, author:, account: author.account, shared_link: true,
                                 except_field_types: %w[phone payment stamp])
    page.current_window.resize_to(320, 800)
    visit start_form_path(slug: template.slug)
    fill_in 'Email', with: 'signer@example.test'
    click_button 'Start'
    fill_in 'First Name', with: 'Partial entry'
    signing_path = page.current_path

    # Initial Assert
    expect(page).to have_field('First Name', with: 'Partial entry')
    expect(page.evaluate_script('window.innerWidth')).to eq(320)
    expect(page.evaluate_script('document.querySelector("footer").scrollWidth')).to be <= 320

    # Act
    [privacy_policy_path, terms_of_use_path, about_path].each do |path|
      link = find("footer a[href='#{path}']")
      page.execute_script('arguments[0].scrollIntoView({ block: "center" }); arguments[0].focus()', link)
      expect(page.evaluate_script('document.activeElement === arguments[0]', link)).to be(true)
      legal_window = window_opened_by { page.driver.browser.keyboard.type(:enter) }

      # Assert
      within_window(legal_window) do
        expect(page).to have_current_path(path)
        expect(page).to have_css('main h1')
      end
      legal_window.close
    end

    expect(page).to have_current_path(signing_path)
    expect(page).to have_field('First Name', with: 'Partial entry')
  end
end
