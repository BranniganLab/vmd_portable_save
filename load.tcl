# Repository compatibility entrypoint: register the library, then load this directory.
# Generated configuration loaders embed library modules followed by load-startup.tcl.
source [file join [file dirname [file normalize [info script]]] load-library.tcl]
return [source [file join [file dirname [file normalize [info script]]] load-startup.tcl]]
