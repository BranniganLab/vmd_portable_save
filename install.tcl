# Launch the graphical installer when sourced, or use command-line options under tclsh.
namespace eval ::portable_install {variable here [file dirname [file normalize [info script]]]}
source $::portable_install::here/installer.tcl

# Ask for modal confirmation of -standard, -developer or -uninstall. Any other
# action raises an error. On approval, run portable_install and show its result
# in .portableInstall.status or show an error dialog on failure.
proc ::portable_install::confirm {action} {
    variable rc
    variable base
    variable repo
    set details [dict get [dict create -standard "Copy runtime files under $base and register them." \
        -developer "Register the checkout at $repo." -uninstall "Remove the startup registration. Installed copies remain available to open VMD sessions."] $action]
    if {[tk_messageBox -parent .portableInstall -type yesno -default no -message "$details\nUpdate $rc and back it up if present?"] ne "yes"} return
    if {[catch {portable_install $action} result]} {
        tk_messageBox -parent .portableInstall -icon error -message $result
    } else {.portableInstall.status configure -text $result}
}

# Present mode, installation status and install/update/removal controls.
proc ::portable_install::dialog {} {
    variable mode
    set w .portableInstall
    if {[winfo exists $w]} {raise $w; return}
    if {[catch {portable_install -status} status]} {
        tk_messageBox -icon error -title "Install VMD Portable Save" -message $status
        return
    }
    set mode -standard
    toplevel $w
    wm title $w "Install VMD Portable Save"
    pack [ttk::label $w.status -text $status -wraplength 480] -padx 16 -pady 12
    foreach {key label} {standard {Standard — install a copy} developer {Developer — use this checkout}} {
        pack [ttk::radiobutton $w.$key -text $label -variable ::portable_install::mode -value -$key] -anchor w -padx 16
    }
    pack [ttk::button $w.remove -text Uninstall -command {::portable_install::confirm -uninstall}] \
        [ttk::button $w.close -text Close -command {destroy .portableInstall}] \
        [ttk::button $w.install -text "Install / Update" -command {::portable_install::confirm $::portable_install::mode}] -side left -padx 12 -pady 14
}

if {[info exists argv0] && [file normalize $argv0] eq [file normalize [info script]] && ![llength [info commands molinfo]]} {
    puts [portable_install {*}$argv]
} else {
    ::portable_install::dialog
}
