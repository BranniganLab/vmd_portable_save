# Optional Tk interface. Sourcing never requires a display.
namespace eval ::portable_ui {}

# Request cooperative cancellation without interrupting a native VMD writer.
proc ::portable_ui::cancel {} {
    set ::portable_common::cancel 1
    .portableProgress.status configure -text "Cancelling…"
    .portableProgress.cancel configure -state disabled
}

# Refresh elapsed time and progress at most ten times per second within each stage.
proc ::portable_ui::progress {label done total} {
    variable started
    variable last
    variable stage
    set now [clock milliseconds]
    if {$stage eq $label && $now-$last < 100} return
    set stage $label
    set last $now
    set w .portableProgress
    $w.status configure -text "$label    [expr {($now-$started)/1000}] s"
    if {$total} {
        $w.bar stop
        $w.bar configure -mode determinate -maximum $total -value $done
    } else {
        $w.bar configure -mode indeterminate
        $w.bar start
    }
    update
}

# Run a console command with a modal progress window and restore the previous grab.
proc ::portable_ui::run {parent command} {
    variable started
    variable last
    variable stage
    set started [clock milliseconds]
    set last 0
    set stage {}
    set previous [grab current $parent]
    set hadObserver [info exists ::portable_common::observer]
    if {$hadObserver} {set previousObserver $::portable_common::observer}
    set w [toplevel .portableProgress]
    wm title $w "Bundle progress"
    wm transient $w $parent
    wm protocol $w WM_DELETE_WINDOW ::portable_ui::cancel
    pack [ttk::label $w.status -text Preparing] [ttk::progressbar $w.bar -length 320] \
        [ttk::button $w.cancel -text Cancel -command ::portable_ui::cancel] -padx 18 -pady 8
    try {
        tkwait visibility $w
        grab $w
        set ::portable_common::observer ::portable_ui::progress
        return [{*}$command]
    } finally {
        if {$hadObserver} {
            set ::portable_common::observer $previousObserver
        } else {
            unset -nocomplain ::portable_common::observer
        }
        destroy $w
        if {$previous ne "" && [winfo exists $previous]} {grab $previous}
    }
}

# Attach once to the native File menu after construction or when sourced late.
proc ::portable_ui::attach {window} {
    if {$window ne ".viewmaster" || [package provide ViewMaster] ne "2.6"} return
    set menu $window.menubar.file.menu
    if {![winfo exists $menu]} return
    ::portable_viewmaster::install
    if {![catch {$menu index "Save Bundle…"}]} return
    $menu add separator
    $menu add command -label "Load Bundle…" -command {::portable_ui::open load}
    $menu add command -label "Save Bundle…" -command {::portable_ui::open save}
}

# Observe newly mapped ViewMaster windows without loading Tk or the plugin.
proc ::portable_ui::watch {} {
    if {![llength [info commands bind]]} return
    set hook {::portable_ui::attach %W}
    if {[string first $hook [bind Toplevel <Map>]] < 0} {bind Toplevel <Map> +$hook}
    attach .viewmaster
}
::portable_ui::watch

namespace eval ::portable_ui {
    foreach {name initial} {prefs {} timer {} sceneTimer {} photos {} running 0} {
        variable $name
        if {![info exists $name]} {set $name $initial}
    }
    unset name initial
}

# Clear remembered controls after loading another scene.
proc ::portable_ui::forget {} {
    variable prefs
    set prefs {}
}

# Release preview resources and pending callbacks before closing.
proc ::portable_ui::close_dialog {} {
    variable timer
    variable photos
    variable running
    variable sceneTimer
    variable form
    if {$running} return
    after cancel $timer
    after cancel $sceneTimer
    trace remove variable form(path) write ::portable_ui::schedule
    foreach field {first last skip} {
        foreach key [array names form $field,*] {
            trace remove variable form($key) write ::portable_ui::schedule
        }
    }
    foreach img $photos {catch {image delete $img}}
    set photos {}
    variable drafts
    set drafts {}
    destroy .portableBundle
    variable destination
    array unset destination
}

# Coalesce edits before recalculating potentially expensive previews.
proc ::portable_ui::schedule {args} {
    variable timer
    after cancel $timer
    set timer [after 120 ::portable_ui::refresh]
}

# Combine edits into the save path. Clear the target for incomplete input
# or names that could escape the parent directory.
proc ::portable_ui::edit_destination {args} {
    variable destination
    variable form
    set name $destination(name)
    if {$destination(parent) eq "" || [string trim $name] eq "" ||
        $name in {. ..} || [regexp {[/\\]} $name] || [file pathtype $name] ne "relative"} {
        set form(path) {}
    } else {
        set form(path) [file join $destination(parent) $name]
    }
    schedule
}

# Populate both save fields from a bundle path without triggering an
# intermediate destination change. An empty path starts a fresh save.
proc ::portable_ui::set_save_path {path} {
    variable destination
    variable form
    trace remove variable destination write ::portable_ui::edit_destination
    set destination(parent) [file dirname $path]
    set destination(name) [file tail $path]
    if {$path eq ""} {set destination(parent) {}}
    trace add variable destination write ::portable_ui::edit_destination
    set form(path) $path
}

# Choose a parent while retaining the typed name, or pick a complete bundle
# for saving or loading. Cancel leaves the fields unchanged.
proc ::portable_ui::browse {{parent 0}} {
    variable form
    variable destination
    set title [expr {$parent ? "Choose a parent directory" : "Choose a bundle directory"}]
    set path [tk_chooseDirectory -parent .portableBundle -mustexist 1 -title $title]
    if {$path eq ""} return
    if {$parent} {
        set destination(parent) $path
        focus .portableBundle.top.name
        .portableBundle.top.name selection range 0 end
    } elseif {$form(mode) eq "save"} {
        set_save_path $path
    } else {
        set form(path) $path
    }
}

# Fit a scrollable viewport to its content, with a screen-dependent height cap.
# Tk supplies the content dimensions when controls are shown or hidden.
proc ::portable_ui::fit_scroll_content {canvas width height} {
    set limit [expr {max(1, min(480, [winfo screenheight $canvas] - 350))}]
    $canvas configure -scrollregion [list 0 0 $width $height] -height [expr {min($height, $limit)}]
}

# Reveal a focused descendant of the save form, moving only as far as needed.
# Ignore focus changes outside the canvas and controls that are already visible.
proc ::portable_ui::reveal_focus {body widget} {
    if {![string match "$body.*" $widget] || ![winfo ismapped $widget]} return
    set canvas [winfo parent $body]
    set height [winfo height $body]
    set top [expr {[winfo rooty $widget] - [winfo rooty $body]}]
    set bottom [expr {$top + [winfo height $widget]}]
    lassign [$canvas yview] first last
    if {$top < $first * $height} {
        $canvas yview moveto [expr {double($top) / $height}]
    } elseif {$bottom > $last * $height} {
        $canvas yview moveto [expr {double($bottom) / $height - ($last - $first)}]
    }
}

# Create a reusable scrollable interior, keeping action buttons visible.
proc ::portable_ui::scroll {w} {
    canvas $w.c -width 890 -height [expr {min(480,[winfo screenheight $w]-350)}] -highlightthickness 0
    ttk::scrollbar $w.s -command [list $w.c yview]
    $w.c configure -yscrollcommand [list $w.s set]
    pack $w.s -side right -fill y
    pack $w.c -fill both -expand 1
    set body [ttk::frame $w.c.body -padding 6]
    $w.c create window 0 0 -anchor nw -window $body
    bind $body <Configure> [list $w.c configure -scrollregion [list 0 0 %w %h]]
    bind $w.c <Configure> [list $w.c itemconfigure 1 -width %w]
    return $body
}

# Open a single save or load form with the last successful destination.
proc ::portable_ui::open {mode} {
    variable form
    variable body
    variable running
    variable sceneTimer
    if {$running} return
    close_dialog
    array unset form
    array set form [list mode $mode path $::portable_snapshot::latest best 0]
    set w [toplevel .portableBundle]
    wm title $w "[string totitle $mode] Bundle"
    wm protocol $w WM_DELETE_WINDOW ::portable_ui::close_dialog
    set top [ttk::frame $w.top -padding 10]
    pack $top -fill x
    grid columnconfigure $top 1 -weight 1
    if {$mode eq "save"} {
        set_save_path $form(path)
        grid [ttk::label $top.label -text "Parent directory"] \
            [ttk::entry $top.parent -textvariable ::portable_ui::destination(parent)] \
            [ttk::button $top.b -text Browse… -command {::portable_ui::browse 1}] -sticky ew
        grid [ttk::label $top.nameLabel -text "Bundle name"] \
            [ttk::entry $top.name -textvariable ::portable_ui::destination(name)] \
            [ttk::button $top.existing -text "Existing bundle…" -command ::portable_ui::browse] -sticky ew
        grid configure $top.parent $top.name -padx 8 -pady 2
    } else {
        grid [ttk::label $top.label -text "Bundle to load"] \
            [ttk::entry $top.path -textvariable ::portable_ui::form(path)] \
            [ttk::button $top.b -text Browse… -command ::portable_ui::browse] -sticky ew
        grid configure $top.path -padx 8
    }
    set foot [ttk::frame $w.foot -padding 10]
    pack $foot -side bottom -fill x
    pack [ttk::button $foot.go -text [expr {$mode eq "save" ? "Save Bundle" : "Load"}] -command ::portable_ui::submit] -side right
    pack [ttk::button $foot.cancel -text Cancel -command ::portable_ui::close_dialog] -side right -padx 8
    pack [ttk::frame $w.middle] -expand 1 -fill both
    if {$mode eq "save"} {
        ttk::label $w.summary -textvariable ::portable_ui::summary -wraplength 840 -padding 8
        pack $w.summary -before $w.middle -side bottom -fill x
        set body [scroll $w.middle]
        bind $w <FocusIn> [list ::portable_ui::reveal_focus $body %W]
        bind $body <Configure> [list ::portable_ui::fit_scroll_content $w.middle.c %w %h]
        $w.middle.c configure -width [expr {min(990, [winfo screenwidth $w] - 60)}]
        pack [ttk::button $foot.reset -text "Reset" -command {::portable_ui::save_form 1}] -side left
        save_form 0
    } else {
        load_form $w.middle
        trace add variable form(path) write ::portable_ui::schedule
    }
    refresh
    if {$mode eq "load"} {
        watch_load_eligibility
    } else {
        set sceneTimer [after 200 [list ::portable_ui::watch_save_scene [save_scene_counts]]]
    }
}

# Add a bound boolean control and refresh estimates when it changes.
proc ::portable_ui::flag {w key title} {
    pack [ttk::checkbutton $w -text $title -variable ::portable_ui::form($key) -command ::portable_ui::schedule] -anchor w
}

# Build a read-only choice control bound to a form field.
proc ::portable_ui::choice {w key values width} {
    ttk::combobox $w -width $width -state readonly -values $values -textvariable ::portable_ui::form($key)
    bind $w <<ComboboxSelected>> ::portable_ui::schedule
    return $w
}

# Set a field only when a valid previous value is unavailable.
proc ::portable_ui::default_field {key value} {
    variable form
    if {![info exists form($key)]} {set form($key) $value}
}

# Return the bundle-only molecule IDs that still have an explicit save action.
proc ::portable_ui::bundle_only_choices {} {
    variable rows
    variable form
    set affected {}
    foreach id [dict keys $rows] {
        if {[info exists form(action,$id)] && $form(action,$id) in {Retain Remove}} {lappend affected $id}
    }
    return $affected
}

# Return whether a normalized path identifies a current or invalidated session source.
proc ::portable_ui::known_source {path} {
    return [expr {[dict exists $::portable_snapshot::sessions $path] ||
        [dict exists $::portable_snapshot::stale $path]}]
}

# Allow recovery from a stale source in a new or empty directory.
proc ::portable_ui::new_destination {path} {
    return [expr {$path ne "" && ![known_source [file normalize $path]] &&
        (![file exists $path] || ([file isdirectory $path] &&
        ![catch {::portable_format::directory_entries $path} entries] && ![llength $entries]))}]
}

# Populate controls from live molecules, previous preferences and unloaded bundle entries.
# Reset defaults for the selected source. Preserve in-progress edits when
# rebuilding rows for a changed live scene.
proc ::portable_ui::save_form {reset {preserve 0}} {
    variable form
    variable body
    variable prefs
    variable source
    variable rows
    variable suspended
    variable drafts
    set path $form(path)
    set previousSource [expr {[info exists source] ? $source : ""}]
    if {!$reset && !$preserve} {
        set source $::portable_snapshot::latest
        set destination [file normalize $path]
        if {[known_source $destination]} {set source $destination}
    }
    set a {}
    if {$source ne "" && ![catch {::portable_snapshot::association $source} found]} {set a $found}
    set blocked [expr {$source ne "" && [dict exists $::portable_snapshot::stale $source]}]
    if {$blocked && $source eq $previousSource && ($reset || $preserve)} {
        # Preserve the blocked source and its visible choices across Reset and row rebuilds.
        if {$reset} {schedule}
        return
    }
    set draft {}
    if {$reset} {dict unset prefs $source; dict unset drafts $source}
    if {$preserve} {
        set draft [dict replace [array get form] note [$body.meta.note get 1.0 end-1c]]
    } else {
        set suspended {}
    }
    if {!$reset && !$preserve && [dict exists $drafts $source]} {
        set draft [dict get $drafts $source]
    }
    foreach key [array names form] {
        if {$key ne "path"} {unset form($key)}
    }
    if {!$reset && [dict exists $prefs $source]} {
        array set form [dict remove [dict get $prefs $source] path]
    }
    if {$draft ne ""} {array set form [dict remove $draft path storedRows]}
    set form(mode) save
    foreach {k v} {validate 0 note {}} {default_field $k $v}
    if {$a eq "" && !$blocked} {set source {}}
    set linked {}
    set rows {}
    if {$a ne ""} {
        set manifest [::portable_format::read_data $source/manifest.tcldata]
        if {$draft eq ""} {set form(note) [::portable_format::bundle_note $manifest]}
        dict for {id row} [dict get $a rows] {
            set m [dict get $row live]
            if {$m eq ""} {
                dict set rows $id [list [dict get $manifest molecules $id name] {Retain Remove}]
            } else {dict set linked $m $id}
        }
    }
    if {$blocked && [dict exists $draft storedRows]} {
        dict for {id row} [dict get $draft storedRows] {
            if {![string is integer -strict $id]} {dict set rows $id $row}
        }
    }
    foreach m [molinfo list] {
        set actions [list "Data + views"]
        if {[dict exists $linked $m]} {lappend actions "Views only"}
        dict set rows $m [list [lindex [molinfo $m get name] 0] $actions]
    }
    foreach child [winfo children $body] {destroy $child}
    set liveIDs [molinfo list]
    if {[llength $liveIDs] > 1} {
        set tools [ttk::frame $body.tools]
        pack $tools -fill x
        foreach {key label} {reuse {Views only where possible} save {Data + views for all} apply {Apply first row’s frames to all}} {
            if {$key eq "reuse" && ![dict size $linked]} continue
            pack [ttk::button $tools.$key -text $label -command [list ::portable_ui::bulk $key]] -side left -padx 3
        }
    }
    set t [ttk::frame $body.table]
    pack $t -fill x -pady 6
    set col 0
    foreach label {Molecule Update Frames Topology {Update size}} {
        grid [ttk::label $t.h$col -text $label] -row 0 -column $col -sticky w -padx 5
        incr col
    }
    grid columnconfigure $t 0 -weight 1
    grid columnconfigure $t 4 -minsize 125
    set r 0
    dict for {m data} $rows {
        incr r
        lassign $data name actions
        default_field action,$m [lindex $actions 0]
        if {$form(action,$m) ni $actions} {set form(action,$m) [lindex $actions 0]}
        set live [string is integer -strict $m]
        set caption [expr {$live ? "$m  $name" : "$name (bundle only)"}]
        grid [ttk::label $t.name$m -text $caption -wraplength 260] -row $r -column 0 -sticky w -padx 5
        grid [choice $t.action$m action,$m $actions 14] -row $r -column 1 -sticky w -padx 5
        grid [ttk::label $t.size$m -text —] -row $r -column 4 -sticky w -padx 5
        if {!$live} continue
        bind $t.action$m <<ComboboxSelected>> ::portable_ui::update_controls
        foreach {key value} {frames Required first 0 last last skip 1 file {}} {default_field $key,$m $value}
        set candidates [::portable_snapshot::topologies $m {psf parm7 tpr}]
        default_field topology,$m [expr {[llength $candidates] == 1 ? "Auto" : "None"}]
        if {($form(topology,$m) eq "File" && ![file readable $form(file,$m)]) ||
            ($form(topology,$m) eq "Auto" && [llength $candidates] != 1)} {set form(topology,$m) None}
        set count [molinfo $m get numframes]
        set labels [list "Frames used by views" "All $count frames" "Single frame" "Frame range"]
        grid [ttk::combobox $t.frames$m -values $labels -width 21 -state readonly] -row $r -column 2 -sticky w -padx 5
        bind $t.frames$m <<ComboboxSelected>> [list ::portable_ui::choose_frames $m $t.frames$m]
        grid [ttk::menubutton $t.top$m -menu $t.top$m.menu -width 15] -row $r -column 3 -sticky w -padx 5
        set menu [menu $t.top$m.menu -tearoff 0]
        $menu add radiobutton -label None -value None -variable ::portable_ui::form(topology,$m) -command ::portable_ui::schedule
        if {[llength $candidates] == 1} {
            $menu add radiobutton -label [file tail [lindex $candidates 0]] -value Auto \
                -variable ::portable_ui::form(topology,$m) -command ::portable_ui::schedule
        }
        if {[file readable $form(file,$m)]} {
            $menu add radiobutton -label [file tail $form(file,$m)] -value File \
                -variable ::portable_ui::form(topology,$m) -command ::portable_ui::schedule
        }
        $menu add command -label "Choose file…" -command [list ::portable_ui::pick $m]
        incr r
        set f [ttk::frame $t.range$m]
        grid $f -row $r -column 2 -columnspan 3 -sticky w -padx 5
        foreach {k label} {first First last Last skip Stride} {
            ttk::label $f.label$k -text $label
            ttk::entry $f.$k -width 6 -textvariable ::portable_ui::form($k,$m)
            trace add variable form($k,$m) write ::portable_ui::schedule
        }
        incr r
        grid [ttk::label $t.detail$m -wraplength 640] -row $r -column 2 -columnspan 3 -sticky w -padx 5
    }
    pack [ttk::label $body.saveEstimate -wraplength 760] -fill x -padx 5 -pady {0 8}
    pack [ttk::separator $body.afterSizes] -fill x
    set meta [ttk::frame $body.meta]
    pack $meta -fill x -padx 5 -pady 10
    pack [ttk::label $meta.label -text "Note (optional)"] -anchor w -pady {0 3}
    pack [text $meta.note -height 4 -wrap word] -fill x
    $meta.note insert end $form(note)
    bind $meta.note <KeyRelease> ::portable_ui::schedule
    set adv [ttk::frame $body.advanced]
    pack $adv -fill x -padx 5
    flag $adv.validate validate "Verify saved trajectories (takes longer)"
    ttk::label $adv.validationSpace -wraplength 320
    pack configure $adv.validate -side left
    if {[list write ::portable_ui::destination_changed] ni [trace info variable form(path)]} {
        trace add variable form(path) write ::portable_ui::destination_changed
    }
    destination_actions
    update_controls [expr {!$preserve}]
}

# Translate the readable frame label to the saved selection mode.
proc ::portable_ui::choose_frames {m widget} {
    variable form
    set form(frames,$m) [lindex {Required All Single Range} [$widget current]]
    schedule
}

# Show only the frame fields needed by the selected mode.
proc ::portable_ui::frame_inputs {frame mode} {
    foreach k {first last skip} {pack forget $frame.label$k $frame.$k}
    if {$mode ni {Single Range}} {grid remove $frame; return}
    grid $frame
    $frame.labelfirst configure -text [expr {$mode eq "Single" ? "Frame index" : "First"}]
    set fields [expr {$mode eq "Single" ? "first" : "first last skip"}]
    foreach k $fields {pack $frame.label$k $frame.$k -side left -padx 3}
}

# Choose an explicit topology file for a single live molecule.
proc ::portable_ui::pick {m} {
    variable form
    variable body
    set menu $body.table.top$m.menu
    set path [tk_getOpenFile -parent .portableBundle -filetypes {{{Topology files} {.psf .parm7 .prmtop .tpr}}}]
    if {$path eq "" || ![winfo exists $menu] || $m ni [molinfo list]} return
    set index [$menu index end]
    if {$index > 0 && [$menu type [expr {$index-1}]] eq "radiobutton" &&
        [$menu entrycget [expr {$index-1}] -value] eq "File"} {
        $menu delete [expr {$index-1}]
        incr index -1
    }
    $menu insert $index radiobutton -label [file tail $path] -value File \
        -variable ::portable_ui::form(topology,$m) -command ::portable_ui::schedule
    set form(topology,$m) File
    set form(file,$m) $path
    schedule
}

# Rebuild options for a different associated bundle. Keep the current source
# when choosing an independent destination. Defer recalculating the estimate.
# Tcl supplies the traced variable name, index and operation, which are unused.
proc ::portable_ui::destination_changed {name index operation} {
    variable form
    variable source
    set destination [file normalize $form(path)]
    if {$destination ne $source && [known_source $destination]} {
        variable body
        variable drafts
        variable suspended
        set draft [dict replace [array get form] note [$body.meta.note get 1.0 end-1c]]
        dict for {m ignored} $suspended {dict set draft action,$m "Views only"}
        variable rows
        dict set drafts $source [dict replace $draft storedRows $rows]
        save_form 0
        return
    }
    destination_actions
    update_controls
}

# Restrict live molecule updates to the associated destination. Temporarily
# remember views-only choices while the user edits the bundle directory.
proc ::portable_ui::destination_actions {} {
    variable source
    variable form
    variable rows
    variable body
    variable suspended
    set updating [expr {$source ne "" && [file isfile $form(path)/manifest.tcldata]
        && [file normalize $form(path)] eq $source}]
    if {[winfo exists $body.tools.reuse]} {
        $body.tools.reuse configure -state [expr {$updating ? "normal" : "disabled"}]
    }
    dict for {m data} $rows {
        if {![string is integer -strict $m]} continue
        set actions [lindex $data 1]
        if {!$updating || "Views only" ni $actions} {
            if {$form(action,$m) eq "Views only"} {dict set suspended $m 1}
            set form(action,$m) "Data + views"
            $body.table.action$m configure -values [list "Data + views"] -state disabled
        } else {
            if {[dict exists $suspended $m]} {
                set form(action,$m) "Views only"
                dict unset suspended $m
            }
            $body.table.action$m configure -values $actions -state readonly
        }
    }
}

# Apply a bulk action to eligible live rows without touching bundle-only choices.
proc ::portable_ui::bulk {action} {
    variable suspended
    variable rows
    variable form
    variable body
    destination_actions
    set first {}
    dict for {m data} $rows {
        if {![string is integer -strict $m]} continue
        if {$first eq ""} {set first $m}
        switch $action {
            reuse {if {[$body.table.action$m instate !disabled]} {set form(action,$m) "Views only"}}
            save {
                set form(action,$m) "Data + views"
                dict unset suspended $m
            }
            apply {foreach k {frames first last skip} {set form($k,$m) $form($k,$first)}}
        }
    }
    update_controls
}

# Reflect action changes immediately, before deferred scene capture and estimation.
proc ::portable_ui::update_controls {{defer 1}} {
    variable form
    variable body
    variable rows
    set t $body.table
    dict for {m data} $rows {
        if {![string is integer -strict $m]} continue
        set saving [expr {$form(action,$m) eq "Data + views"}]
        set mode $form(frames,$m)
        if {$saving} {
            $t.frames$m configure -state readonly
            $t.frames$m current [lsearch -exact {Required All Single Range} $mode]
            set label $form(topology,$m)
            if {$label eq "File"} {set label [file tail $form(file,$m)]}
            if {$label eq "Auto"} {set label [$t.top$m.menu entrycget 1 -label]}
            $t.top$m configure -text $label -state normal
        } else {
            $t.frames$m configure -state normal
            $t.frames$m set "Previously saved"
            $t.frames$m configure -state disabled
            $t.top$m configure -text "Previously saved" -state disabled
        }
        frame_inputs $t.range$m [expr {$saving ? $mode : ""}]
    }
    if {$defer} {schedule}
}

# Refresh destination actions, row labels, and topology notes from the current form.
# Return save options. Reuse the supplied capture for row inclusion when available.
proc ::portable_ui::refresh_save_controls_and_get_args {{capture {}}} {
    variable form
    variable rows
    variable source
    variable body
    destination_actions
    update_controls 0
    set views all
    set form(note) [$body.meta.note get 1.0 end-1c]
    set args [list -views $views -validate $form(validate)]
    if {$source ne ""} {lappend args -from $source}
    set frames {}
    set topology {}
    set reuse {}
    set retain {}
    set remove {}
    set included {}
    if {$capture eq ""} {set capture [::portable_snapshot::capture_views $views]}
    dict for {id e} [dict get $capture molecules] {
        lappend included [dict get $e sourceMolid]
    }
    set t $body.table
    dict for {m data} $rows {
        set action $form(action,$m)
        $t.size$m configure -text —
        if {$action eq "Retain"} {lappend retain $m; continue}
        if {$action eq "Remove"} {lappend remove $m; continue}
        set saving [expr {$action eq "Data + views"}]
        set mode $form(frames,$m)
        grid remove $t.detail$m
        if {$m ni $included} {
            $t.detail$m configure -text "Molecular data will not be included"
            grid $t.detail$m
            continue
        }
        if {!$saving} {
            lappend reuse $m
            continue
        }
        switch $mode {
            Required {dict set frames $m {}}
            All {dict set frames $m {-all}}
            Single {
                set index $form(first,$m)
                if {![string is integer -strict $index] || $index < 0} {
                    error "Enter a nonnegative integer for the frame index of molecule $m."
                }
                dict set frames $m [list -frame $index]
            }
            Range {dict set frames $m [list -beg $form(first,$m) -end $form(last,$m) -skip $form(skip,$m)]}
        }
        set paths [::portable_snapshot::topologies $m {psf parm7 tpr}]
        set note {}
        set topologyLabel None
        switch $form(topology,$m) {
            None {
                dict set topology $m none
                if {[llength $paths] > 1} {set note "Multiple candidate topologies. None selected."}
            }
            Auto {
                if {[llength $paths] == 1} {set topologyLabel [file tail [lindex $paths 0]]} else {set note "No unique topology. Choose a file to include one."}
            }
            File {
                set topologyLabel [file tail $form(file,$m)]
                dict set topology $m $form(file,$m)
            }
        }
        $t.top$m configure -text $topologyLabel
        if {$note ne ""} {$t.detail$m configure -text $note; grid $t.detail$m}
    }
    return [concat $args [list -frames $frames -topology $topology -reuse $reuse -retain $retain -remove $remove]]
}

# Ask before expanding an unavailable reused frame into a complete molecule rewrite.
proc ::portable_ui::offer_save {m message} {
    variable form
    if {[tk_messageBox -parent .portableBundle -type yesno -default no -message "$message\nSwitch this molecule to Data + views?"] eq "yes"} {
        set form(action,$m) "Data + views"
        schedule
    }
}

# Place each estimate and diagnostic beside its related Save Bundle controls.
proc ::portable_ui::show_save_estimate {estimate options} {
    variable body
    variable form
    variable summary
    set written 0
    set reused 0
    dict for {id row} [dict get $estimate molecules] {
        set m [dict get $row live]
        if {$m eq ""} {set m $id}
        switch $form(action,$m) {
            {Data + views} {if {![dict exists $row preserved]} {incr written}}
            {Views only} {incr reused}
        }
    }
    set bytes [::portable_snapshot::human [dict get $estimate write]]
    if {![file isfile $form(path)/manifest.tcldata]} {
        set final [::portable_snapshot::human [dict get $estimate final]]
        set text "This save will create a new bundle (estimated size $final)."
    } elseif {$written == 0 && ![llength [dict get $options -remove]]} {
        set text "This save will replace the stored views (estimated write size $bytes)."
    } elseif {$written && $reused && ![llength [dict get $options -remove]]} {
        set noun [expr {$written == 1 ? "molecule" : "molecules"}]
        set text "This save will replace the stored views and write data for $written $noun (estimated write size $bytes)."
    } else {
        set text "This save will replace the stored molecular data and views (estimated write size $bytes)."
    }
    if {[dict get $estimate spaceWarning] ne ""} {
        set peak [::portable_snapshot::human [dict get $estimate peakWithCopies]]
        set free [::portable_snapshot::human [dict get $estimate free]]
        if {[dict get $estimate peakWithCopies] > [dict get $estimate peak]} {
            append text "\nIf reused files must be copied, this save may need $peak including temporary files. $free is available."
        } else {
            append text "\nThis save may need $peak including temporary files. $free is available."
        }
    }
    $body.saveEstimate configure -text $text
    set messages [lmap diagnostic [dict get $estimate diagnostics] {dict get $diagnostic message}]
    if {$form(validate)} {
        set bytes [::portable_snapshot::human [dict get $estimate validationBytes]]
        $body.advanced.validationSpace configure -text "Estimated temporary space for validation: $bytes"
        pack $body.advanced.validationSpace -after $body.advanced.validate -side left -padx 12
    }
    set summary [join $messages \n]
}

# Return molecule IDs and frame counts without capturing views or coordinates.
proc ::portable_ui::save_scene_counts {} {
    set counts {}
    foreach m [molinfo list] {
        dict set counts $m [molinfo $m get numframes]
    }
    return $counts
}

# Debounce preview updates when molecule membership or frame counts change.
# The dialog cancels this timer on close or mode change.
proc ::portable_ui::watch_save_scene {previous} {
    variable sceneTimer
    variable running
    if {![winfo exists .portableBundle]} return
    if {!$running} {
        set current [save_scene_counts]
        if {$current ne $previous} {schedule}
        set previous $current
    }
    set sceneTimer [after 200 [list ::portable_ui::watch_save_scene $previous]]
}

# Reconcile molecule rows and trajectory lengths with the live session.
proc ::portable_ui::refresh_molecule_rows {} {
    variable rows
    variable body
    set listed [lsearch -all -inline -regexp [dict keys $rows] {^[0-9]+$}]
    if {[lsort -integer $listed] ne [lsort -integer [molinfo list]]} {
        save_form 0 1
        return
    }
    foreach m $listed {
        set widget $body.table.frames$m
        set values [$widget cget -values]
        set label "All [molinfo $m get numframes] frames"
        if {[lindex $values 1] ne $label} {
            $widget configure -values [lreplace $values 1 1 $label]
        }
    }
}

# Recalculate estimates or preview contents and disable publication for invalid selections.
# Return the save arguments used for a successful estimate, or an empty result.
proc ::portable_ui::refresh {} {
    variable form
    variable body
    variable source
    variable summary
    variable running
    variable timer
    after cancel $timer
    if {$running || ![winfo exists .portableBundle]} return
    set go .portableBundle.foot.go
    $go configure -state disabled
    catch {destroy .portableBundle.foot.fix}
    set summary {}
    if {$form(mode) eq "load"} {
        variable loadError
        if {![catch {preview} loadError]} {set loadError {}}
        update_load_eligibility
        return
    }
    $body.saveEstimate configure -text {}
    pack forget $body.advanced.validationSpace
    if {[catch {
        if {$form(path) eq ""} {error "Choose a parent directory and enter a single folder name for the bundle."}
        if {![file isdirectory [file dirname $form(path)]]} {error "Choose an existing parent directory."}
        if {$source ne "" && [dict exists $::portable_snapshot::stale $source]} {error "Stale source"}
        refresh_molecule_rows
        set capture [::portable_snapshot::capture_views all]
        set args [refresh_save_controls_and_get_args $capture]
        lassign [::portable_snapshot::parse_save_options $args] ignored opts seen
        dict set opts -title {}
        dict set opts -description $form(note)
        lappend seen -title -description
        if {[file isdirectory $form(path)] && ![file isfile $form(path)/manifest.tcldata] &&
            [llength [::portable_format::directory_entries $form(path)]]} {
            error "This directory contains other files. Choose a different bundle name."
        }
        set sizes [::portable_snapshot::estimate $form(path) $opts $seen $capture]
        dict for {id row} [dict get $sizes molecules] {
            set m [dict get $row live]
            if {$m eq ""} {set m $id}
            if {[dict exists $row preserved] && [winfo exists $body.table.detail$m] &&
                [winfo manager $body.table.detail$m] ne "" &&
                [$body.table.detail$m cget -text] eq "Molecular data will not be included"} {
                $body.table.detail$m configure -text "Previously saved molecular data will be kept"
            }
            set bytes [dict get $row write]
            set label [::portable_snapshot::human $bytes]
            if {$bytes == 0} {
                switch $form(action,$m) {
                    {Views only} {set label Unchanged}
                    Retain {set label Retained}
                    default {if {[dict exists $row preserved]} {set label Retained}}
                }
            }
            $body.table.size$m configure -text "$label ([dict get $row frames] frames)"
        }
        show_save_estimate $sizes $args
        if {[dict get $sizes partialSmoothing]} {
            set summary [string trim "$summary\nTrajectory smoothing is enabled. Save the full trajectory to preserve the smoothed appearance."]
        }
        if {[info exists form(liveOnly)]} {
            set summary [string trim "Only the live scene will be saved. Stored data from the previous bundle will be omitted.\n$summary"]
        }
    } message opts]} {
        if {$form(mode) eq "save" && $source ne "" &&
            [dict exists $::portable_snapshot::stale $source] &&
            ![dict exists $::portable_snapshot::sessions $source]} {
            set affected [bundle_only_choices]
            set message "Source bundle $source changed or its association failed."
            if {[llength $affected]} {append message " Choices for [join $affected {, }] cannot be applied."}
            append message " Reload the bundle or choose a new directory to save only the live scene."
            if {[new_destination $form(path)]} {
                # Rebuild for a separate save. If Submit discovered the change,
                # require another click after the user sees the revised rows.
                set source {}
                set form(liveOnly) 1
                save_form 0 1
                refresh
                return {}
            }
        }
        set summary $message
        if {[winfo manager .portableBundle.summary] eq ""} {
            pack .portableBundle.summary -before .portableBundle.middle -side bottom -fill x
        }
        set code [dict get $opts -errorcode]
        if {[lindex $code 1] eq "MISSING_FRAME"} {
            pack [ttk::button .portableBundle.foot.fix -text "Review missing frame…" -command [list ::portable_ui::offer_save [lindex $code 2] $message]] -side left
        }
        return
    }
    if {$form(mode) eq "save" && $summary eq ""} {
        pack forget .portableBundle.summary
    } elseif {[winfo manager .portableBundle.summary] eq ""} {
        pack .portableBundle.summary -before .portableBundle.middle -side bottom -fill x
    }
    if {$form(path) ne ""} {$go configure -state normal}
    return $args
}

# Show the completion report in a selectable, left-aligned text window.
# Separate timing details from the result and keep long reports scrollable.
proc ::portable_ui::show_completion {message} {
    regsub {\n((Save|Load) timings \(seconds\):)} $message "\n\n\\1" message
    destroy .portableCompletion
    set w [toplevel .portableCompletion]
    wm title $w "Bundle operation complete"
    set report [ttk::frame $w.report -padding 12]
    set lines [llength [split $message \n]]
    text $report.text -font TkDefaultFont -wrap word -width 64 \
        -height [expr {max(5, min(18, $lines + 2))}] -padx 8 -pady 8 \
        -yscrollcommand [list $report.scroll set]
    ttk::scrollbar $report.scroll -command [list $report.text yview]
    $report.text insert end $message
    $report.text configure -state disabled
    pack $report.scroll -side right -fill y
    pack $report.text -side left -fill both -expand 1
    pack [ttk::button $w.ok -text OK -command [list destroy $w]] -side bottom -anchor e -padx 12 -pady {0 12}
    pack $report -fill both -expand 1
    bind $w <Escape> [list destroy $w]
    bind $w <Return> [list destroy $w]
    focus $w.ok
}

# Confirm replacement and removals, run the selected command and remember successful settings.
proc ::portable_ui::submit {} {
    variable form
    variable running
    variable prefs
    variable summary
    if {$running} return
    set args [refresh]
    if {[.portableBundle.foot.go instate disabled] || ($form(mode) eq "save" && $args eq "")} return
    set path [file normalize $form(path)]
    set running 1
    try {
        if {$form(mode) eq "save"} {
            set metadata [dict create -title {} -description $form(note)]
            set notices {}
            set approval {}
            if {[file exists $path/manifest.tcldata]} {
                ::portable_snapshot::check_destination $path 1
                set signature [::portable_snapshot::signature $path]
                set approval [dict create signature $signature]
                set old [dict get $signature manifest.tcldata]
                lappend notices "Replace the existing bundle at $path?"
                if {[dict get $old version] < 4} {lappend notices "This will upgrade the bundle to version 4."}
            }
            set remove [dict get $args -remove]
            if {[llength $remove]} {lappend notices "Remove molecules [join $remove {, }]?\n$summary"}
            if {[llength $notices] && [tk_messageBox -parent .portableBundle -type yesno -default no -message [join $notices \n]] ne "yes"} {return}
            set result [run .portableBundle [list ::portable_common::run_command portable_save {} \
                [list ::portable_snapshot::run_approved_save $approval $metadata] [list $path {*}$args -timing on -overwrite [expr {$approval ne ""}]]]]
            dict set prefs $path [dict remove [array get form] liveOnly]
        } else {
            set policy [expr {$form(best) ? "best-effort" : "strict"}]
            set result [run .portableBundle [list portable_load $path -viewmaster on -compatibility $policy -timing on]]
        }
        show_completion $result
    } on error {message opts} {
        tk_messageBox -parent .portableBundle -icon error -message $message
        return
    } finally {set running 0}
    close_dialog
}

# Build fixed load controls and a separately scrollable read-only preview.
proc ::portable_ui::load_form {parent} {
    variable body
    set body $parent
    set controls [ttk::frame $body.controls -padding {10 6}]
    pack $controls -side top -fill x
    flag $controls.best best "Best-effort compatibility"
    ttk::label .portableBundle.foot.status -textvariable ::portable_ui::summary -wraplength 340 -justify left

    pack [ttk::frame $body.viewport -padding {10 6}] -fill both -expand 1
    scroll $body.viewport
    set canvas $body.viewport.c
    $canvas configure -width 340 -height 1
    bind $canvas.body <Configure> [list ::portable_ui::fit_scroll_content $canvas %w %h]
}

# Inspect only the manifest and bounded thumbnail paths. Full validation runs at load.
proc ::portable_ui::preview {} {
    variable body
    variable form
    variable photos
    set p $body.viewport.c.body
    foreach child [winfo children $p] {destroy $child}
    foreach img $photos {catch {image delete $img}}
    set photos {}
    set root $form(path)
    if {$root eq ""} {error "Choose a bundle directory."}
    set data [::portable_format::bundle_preview $root]
    set note [dict get $data note]
    if {[string trim $note] ne ""} {
        pack [ttk::label $p.noteHeading -text Note] -pady {4 0}
        pack [ttk::label $p.note -text $note -wraplength 310 -justify left] -anchor w -pady {3 8}
    }
    set molecules [dict get $data molecules]
    if {[dict size $molecules]} {
        pack [ttk::label $p.moleculeHeading -text "Molecules"] -pady {4 4}
    }
    set n 0
    foreach entry [dict values $molecules] {
        set count [dict get $entry frameCount]
        set unit [expr {$count == 1 ? "frame" : "frames"}]
        pack [ttk::label $p.m[incr n] -wraplength 310 -justify left \
            -text "[dict get $entry name] ($count $unit)"] -anchor w
    }
    set savedStateImage {}
    set additionalViews {}
    foreach entry [dict get $data views] {
        set img {}
        if {[dict exists $entry thumbnailPath]} {
            set img [::portable_viewmaster::decode_thumbnail [dict get $entry thumbnailPath]]
            if {$img ne ""} {lappend photos $img}
        }
        set id [dict get $entry id]
        set description [dict get $entry note]
        if {$description eq ""} {set description $id}
        if {$id eq [dict get $data initialView]} {
            set savedStateImage $img
            if {$id ne "current"} {set openingViewName $description}
            continue
        }
        if {$id ne "current"} {lappend additionalViews [list $description $img]}
    }

    set rows [ttk::frame $p.views]
    pack $rows -fill x -pady {12 0}
    grid columnconfigure $rows 0 -weight 1
    grid [ttk::label $rows.heading -text "Views"] -row 0 -column 0 -columnspan 2 -pady {0 4}
    set openingLabel "State at save time:"
    if {[info exists openingViewName]} {set openingLabel "Opening view: $openingViewName"}
    grid [ttk::label $rows.stateLabel -text $openingLabel -wraplength 180 -justify left] -row 1 -column 0 -sticky w -pady 3
    ttk::label $rows.state -image $savedStateImage
    if {$savedStateImage eq ""} {$rows.state configure -text "Preview unavailable"}
    grid $rows.state -row 1 -column 1 -sticky e -padx {8 0} -pady 3

    set row 2
    foreach view $additionalViews {
        lassign $view description img
        grid [ttk::label $rows.description$row -text $description -wraplength 180 -justify left] \
            -row $row -column 0 -sticky w -pady 3
        grid [ttk::label $rows.thumbnail$row -image $img] -row $row -column 1 -sticky e -padx {8 0} -pady 3
        incr row
    }
}

# Update the Load button and status using the last preview result and live session.
proc ::portable_ui::update_load_eligibility {} {
    variable loadError
    variable summary
    set message $loadError
    if {$message eq "" && ([llength [molinfo list]] || [llength $::ViewMaster::viewlist])} {
        set message "Loading this bundle into ViewMaster requires an empty VMD session. Clear the current molecules and views or restart VMD."
    }
    set summary $message
    set go .portableBundle.foot.go
    $go configure -state [expr {$message eq "" ? "normal" : "disabled"}]
    if {$message eq ""} {
        pack forget .portableBundle.foot.status
    } else {
        pack .portableBundle.foot.status -before $go -side bottom -fill x -pady {8 0}
    }
}

# Recheck live load eligibility while the dialog is open, without rebuilding
# the preview. The dialog cancels this timer on close or mode change.
proc ::portable_ui::watch_load_eligibility {} {
    variable sceneTimer
    variable loadError
    variable running
    if {![winfo exists .portableBundle]} return
    if {!$running && [info exists loadError]} {update_load_eligibility}
    set sceneTimer [after 200 ::portable_ui::watch_load_eligibility]
}
