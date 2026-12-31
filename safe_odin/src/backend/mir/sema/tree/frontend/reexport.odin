package frontend

import "diag"

// `frontend` is `diag`'s only importer, so it re-exports what its own parent needs.
Span         :: diag.Span
Sink         :: diag.Sink
Diagnostic   :: diag.Diagnostic
add_source   :: diag.add_source
error        :: diag.error
label        :: diag.label
help         :: diag.help
note         :: diag.note
error_count  :: diag.error_count
render_all   :: diag.render_all
locate       :: diag.locate
display_path :: diag.display_path
