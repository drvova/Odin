package backend

import "mir"

Sink         :: mir.Sink
Span         :: mir.Span
add_source   :: mir.add_source
error        :: mir.error
help         :: mir.help
error_count  :: mir.error_count
render_all   :: mir.render_all
Tree         :: mir.Tree
Package      :: mir.Package
Manifest     :: mir.Manifest
Dependency   :: mir.Dependency
load_tree    :: mir.load_tree
tree_path    :: mir.tree_path
normalize    :: mir.normalize
Checker       :: mir.Checker
make_checker  :: mir.make_checker
check_package :: mir.check_package

Module         :: mir.Module
build_module   :: mir.build_module
destroy_module :: mir.destroy_module
dump_mir       :: mir.dump
locate         :: mir.locate

Body            :: mir.Body
Place           :: mir.Place
Operand         :: mir.Operand
Rvalue          :: mir.Rvalue
Stmt            :: mir.Stmt
Terminator      :: mir.Terminator
Access          :: mir.Access
Type            :: mir.Type
Param           :: mir.Param
Proc_Inst       :: mir.Proc_Inst
RETURN          :: mir.RETURN
GLOBAL          :: mir.GLOBAL
accesses_of     :: mir.accesses_of
reachable_blocks :: mir.reachable_blocks
place_type      :: mir.place_type
project_type    :: mir.project_type
needs_drop      :: mir.needs_drop
is_scalar       :: mir.is_scalar
int_range       :: mir.int_range
path_cname      :: mir.path_cname
component       :: mir.component
op_text         :: mir.op_text
find_main       :: mir.find_main
tests_of        :: mir.tests_of
is_raw       :: mir.is_raw
c_type_of    :: mir.c_type_of
c_shared     :: mir.c_shared
mount_path   :: mir.mount_path
