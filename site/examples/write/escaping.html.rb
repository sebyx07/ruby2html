# frozen_string_literal: true

# Text and attribute values are escaped, so this comment can do no harm.
comment = '<script>alert("Hi")</script> & <b>bold</b>'

h2 'A comment, as its author typed it'
p comment, title: comment

# component writes its argument as it is. Give it only markup you trust.
h2 'Markup of our own'
component '<p>This is <b>bold</b>.</p>'
