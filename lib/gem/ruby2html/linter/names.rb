# frozen_string_literal: true

module Ruby2html
  class Linter
    # What the linter knows about methods by their name alone.
    module Names
      def self.set(names)
        names.split.to_set(&:to_sym).freeze
      end
      private_class_method :set

      # Helpers that write their markup into the output and return nil.
      WRITERS = (Render::OUTPUT_HELPERS + [:render]).to_set.freeze
      # The ones above plus those that write but are not markup of their own.
      OUTPUT = (WRITERS + set('cache cache_if cache_unless concat')).freeze
      # Helpers whose block is captured: what the block returns counts only when
      # it wrote nothing, as in a tag.
      CAPTURING = (OUTPUT + set('capture content_for provide')).freeze

      # Rails helpers (and widespread third-party ones) that only return a
      # value: as a statement of their own they do nothing.
      RETURNING = set(<<~NAMES)
        t translate l localize raw h html_escape escape_once json_escape j escape_javascript cdata_section
        content_tag tag safe_join sanitize sanitize_css strip_tags strip_links simple_format truncate excerpt
        highlight pluralize word_wrap number_to_currency number_to_percentage number_to_phone number_to_human
        number_to_human_size number_with_delimiter number_with_precision time_ago_in_words
        distance_of_time_in_words distance_of_time_in_words_to_now time_tag mail_to phone_to sms_to
        link_to_if link_to_unless link_to_unless_current audio_tag video_tag picture_tag favicon_link_tag
        stylesheet_link_tag javascript_include_tag preload_link_tag auto_discovery_link_tag javascript_tag
        javascript_importmap_tags javascript_import_module_tag csrf_meta_tags csrf_meta_tag csp_meta_tag
        action_cable_meta_tag turbo_frame_tag turbo_stream_from button_tag submit_tag image_submit_tag
        text_field_tag textarea_tag text_area_tag label_tag hidden_field_tag password_field_tag email_field_tag
        number_field_tag range_field_tag phone_field_tag telephone_field_tag url_field_tag search_field_tag
        color_field_tag date_field_tag time_field_tag datetime_field_tag month_field_tag week_field_tag
        file_field_tag checkbox_tag check_box_tag radio_button_tag select_tag field_set_tag form_tag form_for
        fields_for fields options_for_select options_from_collection_for_select grouped_options_for_select
        time_zone_options_for_select collection_select grouped_collection_select collection_check_boxes
        collection_checkboxes collection_radio_buttons date_select time_select datetime_select time_zone_select
        rich_text_area_tag rich_textarea_tag url_for asset_path asset_url image_path image_url dom_id dom_class
        class_names token_list simple_form_for inline_svg_tag inline_svg_pack_tag vite_client_tag
        vite_javascript_tag vite_stylesheet_tag vite_typescript_tag vite_react_refresh_tag javascript_pack_tag
        stylesheet_pack_tag
      NAMES

      # Methods without side effects: a statement that ends in one is lost.
      PURE = set(<<~NAMES)
        [] + % to_s html_safe strftime to_fs to_formatted_s titleize humanize capitalize upcase downcase swapcase
        parameterize to_sentence squish truncate
      NAMES

      # Calls whose result is HTML that is safe to insert unescaped: helpers
      # that build markup and escape their input, escapers, and numbers.
      SAFE_HTML = (RETURNING - set('t translate l localize strip_tags strip_links excerpt pluralize word_wrap raw url_for dom_id
                                    dom_class class_names token_list asset_path asset_url image_path image_url') + set(<<~NAMES)).freeze
        render render_in render_to_string capture content content_for yield_content link_to button_to image_tag form_with
        escape_html escapeHTML unwrapped_html_escape to_json html inline_svg to_i to_f size count length
      NAMES
      # Calls whose result is safe to insert into the script of an <svg>, where
      # HTML escaping is undone: JavaScript escapers and numbers (and JSON, see
      # Values.json?). render writes itself.
      SAFE_SCRIPT = set('to_json j escape_javascript to_i to_f size count length render')
      SAFE = { html: SAFE_HTML, script: SAFE_SCRIPT }.freeze
      # Safe when their receiver and arguments are.
      TRANSPARENT = set(<<~NAMES)
        + * % << [] to_s to_str html_safe join strip lstrip rstrip squish chomp indent freeze dup presence concat sub gsub tr
        first last fetch dig compact flatten reverse sort uniq read root expand_path t translate l localize json_escape
      NAMES
      # They hand on the text they are called on, from its first character.
      SAME_START = set('[] fetch dig require permit to_s to_str strip lstrip chomp squish downcase presence html_safe freeze dup + concat
                          first slice split')

      # The block runs for each element and its value is ignored.
      ITERATORS = set(<<~NAMES)
        each each_with_index each_pair each_key each_value each_slice each_cons each_entry each_char each_line reverse_each
        times upto downto step cycle find_each find_in_batches in_batches
      NAMES
      # The block's values end up in an Array (which a tag's block ignores).
      MAPPERS = set('map collect flat_map collect_concat filter_map')
      # Their block runs on another self (or later): not this region's code.
      FOREIGN_BLOCKS = set('instance_eval instance_exec class_eval module_eval class_exec define_method define_singleton_method')

      # FormBuilder methods that return markup. Those of form_with's builder write it themselves.
      BUILDER_MARKUP = set(<<~NAMES)
        button check_box checkbox collection_check_boxes collection_checkboxes collection_radio_buttons collection_select
        color_field date_field date_select datetime_field datetime_local_field datetime_select email_field fields fields_for
        file_field grouped_collection_select hidden_field label month_field number_field password_field phone_field
        radio_button range_field rich_text_area rich_textarea search_field select submit telephone_field text_area
        text_field textarea time_field time_select time_zone_select url_field week_field weekday_select
      NAMES
      # The ones that only return what their block writes.
      BUILDER_GROUPS = set('fields fields_for')
      # FormBuilder methods that return a value instead of a field.
      BUILDER_READERS = set('object object_name field_id field_name index options multipart multipart? emitted_hidden_id?')
    end
  end
end
