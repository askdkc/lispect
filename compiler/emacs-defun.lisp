; The host's DEFUN declaration creates the registration record. Retain
; that declaration verbatim, including doc strings and optional arity.
; Replace only its definition with a prototype. Source fingerprints and
; exact signatures gate both declaration and implementation generation.
; Public name, C name, required and total arguments, operation, receiver,
; member, byte offset and parameter names. The same schema controls C body
; matching, export signatures and layout assertions for the pinned target.
(defun dp-window-rules () node
  (read-all "
    (windowp fwindowp 1 1 custom any none 0 object)
    (window-valid-p fwindow_valid_p 1 1 custom any none 0 object)
    (window-live-p fwindow_live_p 1 1 custom any none 0 object)
    (window-frame fwindow_frame 0 1 item valid frame 8 window)
    (frame-root-window fframe_root_window 0 1 frame any none 0 frame_or_window)
    (minibuffer-window fminibuffer_window 0 1 frame any none 0 frame)
    (window-minibuffer-p fwindow_minibuffer_p 0 1 custom any none 0 window)
    (frame-first-window fframe_first_window 0 1 frame any none 0 frame_or_window)
    (frame-selected-window fframe_selected_window 0 1 frame any none 0 frame_or_window)
    (frame-old-selected-window fframe_old_selected_window 0 1 frame any none 0 frame)
    (selected-window fselected_window 0 0 custom any none 0)
    (old-selected-window fold_selected_window 0 0 custom any none 0)
    (window-buffer fwindow_buffer 0 1 custom any none 0 window)
    (window-parent fwindow_parent 0 1 item valid parent 32 window)
    (window-top-child fwindow_top_child 0 1 custom any none 0 window)
    (window-left-child fwindow_left_child 0 1 custom any none 0 window)
    (window-next-sibling fwindow_next_sibling 0 1 item valid next 16 window)
    (window-prev-sibling fwindow_prev_sibling 0 1 item valid prev 24 window)
    (window-use-time fwindow_use_time 0 1 number live use_time 240 window)
    (window-pixel-width fwindow_pixel_width 0 1 number valid pixel_width 276 window)
    (window-pixel-height fwindow_pixel_height 0 1 number valid pixel_height 280 window)
    (window-old-pixel-width fwindow_old_pixel_width 0 1 wrapped valid old_pixel_width 284 window)
    (window-old-pixel-height fwindow_old_pixel_height 0 1 wrapped valid old_pixel_height 288 window)
    (window-new-total fwindow_new_total 0 1 item valid new_total 56 window)
    (window-normal-size fwindow_normal_size 0 2 custom any none 0 window horizontal)
    (window-new-normal fwindow_new_normal 0 1 item valid new_normal 64 window)
    (window-new-pixel fwindow_new_pixel 0 1 item valid new_pixel 72 window)
    (window-pixel-left fwindow_pixel_left 0 1 number valid pixel_left 260 window)
    (window-pixel-top fwindow_pixel_top 0 1 number valid pixel_top 264 window)
    (window-left-column fwindow_left_column 0 1 number valid left_col 268 window)
    (window-top-line fwindow_top_line 0 1 number valid top_line 272 window)
    (window-old-body-pixel-width fwindow_old_body_pixel_width 0 1 wrapped live old_body_pixel_width 292 window)
    (window-old-body-pixel-height fwindow_old_body_pixel_height 0 1 wrapped live old_body_pixel_height 296 window)
    (window-hscroll fwindow_hscroll 0 1 number live hscroll 312 window)
    (window-old-point fwindow_old_point 0 1 marker live old_pointm 128 window)
    (window-start fwindow_start 0 1 marker live start 112 window)
    (window-dedicated-p fwindow_dedicated_p 0 1 item live dedicated 184 window)
    (set-window-dedicated-p fset_window_dedicated_p 2 2 write live dedicated 184 window flag)
    (window-prev-buffers fwindow_prev_buffers 0 1 item live prev_buffers 88 window)
    (set-window-prev-buffers fset_window_prev_buffers 2 2 write live prev_buffers 88 window prev_buffers)
    (window-next-buffers fwindow_next_buffers 0 1 item live next_buffers 96 window)
    (set-window-next-buffers fset_window_next_buffers 2 2 write live next_buffers 96 window next_buffers)
    (window-parameters fwindow_parameters 0 1 copy valid window_parameters 200 window)
    (window-parameter fwindow_parameter 2 2 custom any none 0 window parameter)
    (window-display-table fwindow_display_table 0 1 item live display_table 176 window)
    (set-window-display-table fset_window_display_table 2 2 write live display_table 176 window table)
    (set-window-new-normal fset_window_new_normal 1 2 write valid new_normal 64 window size)
    (window-configuration-p fwindow_configuration_p 1 1 custom any none 0 object)
    (window-cursor-type fwindow_cursor_type 0 1 item live cursor_type 208 window)"))

(defun dp-frame-rules () node
  (read-all "
    (framep fframep 1 1 frame any none 0 object)
    (frame-live-p fframe_live_p 1 1 frame any none 0 object)
    (frame-id fframe_id 0 1 frame any none 0 frame)
    (window-system fwindow_system 0 1 frame any none 0 frame)
    (selected-frame fselected_frame 0 0 frame any none 0)
    (old-selected-frame fold_selected_frame 0 0 frame any none 0)
    (frame-list fframe_list 0 0 frame any none 0)
    (frame-parent fframe_parent 0 1 frame any none 0 frame)
    (frame-ancestor-p fframe_ancestor_p 2 2 frame any none 0 ancestor descendant)
    (frame-root-frame fframe_root_frame 0 1 frame any none 0 frame)
    (frame-visible-p fframe_visible_p 1 1 frame any none 0 frame)
    (visible-frame-list fvisible_frame_list 0 0 frame any none 0)
    (frame-focus fframe_focus 0 1 frame any none 0 frame)
    (frame-char-height fframe_char_height 0 1 frame any none 0 frame)
    (frame-char-width fframe_char_width 0 1 frame any none 0 frame)
    (frame-native-width fframe_native_width 0 1 frame any none 0 frame)
    (frame-native-height fframe_native_height 0 1 frame any none 0 frame)
    (frame-text-cols fframe_text_cols 0 1 dimension any cols 368 frame)
    (frame-text-lines fframe_text_lines 0 1 dimension any lines 372 frame)
    (frame-total-cols fframe_total_cols 0 1 dimension any total_cols 384 frame)
    (frame-total-lines fframe_total_lines 0 1 dimension any total_lines 388 frame)
    (frame-text-width fframe_text_width 0 1 dimension any text_width 376 frame)
    (frame-text-height fframe_text_height 0 1 dimension any text_height 380 frame)
    (frame-scroll-bar-width fscroll_bar_width 0 1 frame any none 0 frame)
    (frame-scroll-bar-height fscroll_bar_height 0 1 frame any none 0 frame)
    (frame-fringe-width ffringe_width 0 1 frame any none 0 frame)
    (frame-child-frame-border-width fframe_child_frame_border_width 0 1 frame any none 0 frame)
    (frame-internal-border-width fframe_internal_border_width 0 1 frame any none 0 frame)
    (frame-right-divider-width fright_divider_width 0 1 dimension any right_divider_width 436 frame)
    (frame-bottom-divider-width fbottom_divider_width 0 1 dimension any bottom_divider_width 440 frame)
    (frame-position fframe_position 0 1 frame any none 0 frame)
    (frame-window-state-change fframe_window_state_change 0 1 frame any none 0 frame)
    (frame-pointer-visible-p fframe_pointer_visible_p 0 1 frame any none 0 frame)"))

(defun dp-frame-body ((fn str) (p node) (r node)) node
  (cond
    ((= fn "Fframep")
     (dp-field-match p "
         if (!FRAMEP (object))
           return Qnil;
         switch (XFRAME (object)->output_method)
           {
           case output_initial:
           case output_termcap:
             return Qt;
           case output_x_window:
             return Qx;
           case output_w32:
             return Qw32;
           case output_msdos_raw:
             return Qpc;
           case output_ns:
             return Qns;
           case output_pgtk:
             return Qpgtk;
           case output_haiku:
             return Qhaiku;
           case output_android:
             return Qandroid;
           default:
             emacs_abort ();
           }" "(lp_dp_fr_predicate object 0)"))
    ((= fn "Fframe_live_p")
     (dp-field-match p "
         return ((FRAMEP (object)
                  && FRAME_LIVE_P (XFRAME (object)))
                 ? Fframep (object)
                 : Qnil);" "(lp_dp_fr_predicate object 1)"))
    ((= fn "Fframe_id")
     (dp-field-match p "
         struct frame *f = decode_live_frame (frame);
         if (f->id == 0)
           return Qnil;
         else
           return make_fixnum (f->id);" "(lp_dp_fr_id frame)"))
    ((= fn "Fwindow_system")
     (dp-field-match p "
         Lisp_Object type;
         if (NILP (frame))
           frame = selected_frame;
         type = Fframep (frame);
         if (NILP (type))
           wrong_type_argument (Qframep, frame);
         if (EQ (type, Qt))
           return Qnil;
         else
           return type;" "(lp_dp_fr_system frame)"))
    ((= fn "Fselected_frame")
     (dp-field-match p "
         return selected_frame;" "(dp_fr_global 0)"))
    ((= fn "Fold_selected_frame")
     (dp-field-match p "
         return old_selected_frame;" "(dp_fr_global 1)"))
    ((= fn "Fframe_list")
     (dp-field-match p "
       #ifdef HAVE_WINDOW_SYSTEM
         Lisp_Object list = Qnil, tail, frame;
         FOR_EACH_FRAME (tail, frame)
           if (!FRAME_TOOLTIP_P (XFRAME (frame)))
             list = Fcons (frame, list);
         return Fnreverse (list);
       #else
         return Fcopy_sequence (Vframe_list);
       #endif" "(lp_dp_fr_list 0)"))
    ((= fn "Fframe_parent")
     (dp-field-match p "
         struct frame *f = decode_live_frame (frame);
         struct frame *p = FRAME_PARENT_FRAME (f);
         Lisp_Object parent;
         if (p)
           {
             XSETFRAME (parent, p);
             return parent;
           }
         else
           return Qnil;" "(dp_fr_item (lp_dp_fr_decode frame 1) 32)"))
    ((= fn "Fframe_ancestor_p")
     (dp-field-match p "
         struct frame *af = decode_live_frame (ancestor);
         struct frame *df = decode_live_frame (descendant);
         return frame_ancestor_p (af, df) ? Qt : Qnil;" "(lp_dp_fr_ancestor ancestor descendant)"))
    ((= fn "Fframe_root_frame")
     (dp-field-match p "
         struct frame *f = decode_live_frame (frame);
         struct frame *r = root_frame (f);
         Lisp_Object root;
         XSETFRAME (root, r);
         return root;" "(lp_dp_fr_root frame)"))
    ((= fn "Fframe_visible_p")
     (dp-field-match p "
         CHECK_LIVE_FRAME (frame);
         struct frame *f = XFRAME (frame);
         if (FRAME_VISIBLE_P (f))
           return Qt;
         if (FRAME_ICONIFIED_P (f))
           return Qicon;
         return Qnil;" "(lp_dp_fr_visible frame)"))
    ((= fn "Fvisible_frame_list")
     (dp-field-match p "
         Lisp_Object tail, frame, value = Qnil;
         FOR_EACH_FRAME (tail, frame)
           if (FRAME_VISIBLE_P (XFRAME (frame)))
             value = Fcons (frame, value);
         return value;" "(lp_dp_fr_list 1)"))
    ((= fn "Fframe_focus")
     (dp-field-match p "
         return FRAME_FOCUS_FRAME (decode_live_frame (frame));" "(dp_fr_item (lp_dp_fr_decode frame 1) 48)"))
    ((= fn "Fframe_char_height")
     (dp-field-match p "
       #ifdef HAVE_WINDOW_SYSTEM
         struct frame *f = decode_any_frame (frame);
         if (FRAME_WINDOW_P (f))
           return make_fixnum (FRAME_LINE_HEIGHT (f));
         else
       #endif
           return make_fixnum (1);" "(lp_dp_fr_size frame 468 0)"))
    ((= fn "Fframe_char_width")
     (dp-field-match p "
       #ifdef HAVE_WINDOW_SYSTEM
         struct frame *f = decode_any_frame (frame);
         if (FRAME_WINDOW_P (f))
           return make_fixnum (FRAME_COLUMN_WIDTH (f));
         else
       #endif
           return make_fixnum (1);" "(lp_dp_fr_size frame 464 0)"))
    ((= fn "Fframe_native_width")
     (dp-field-match p "
         struct frame *f = decode_any_frame (frame);
       #ifdef HAVE_WINDOW_SYSTEM
         if (FRAME_WINDOW_P (f))
           return make_fixnum (FRAME_PIXEL_WIDTH (f));
         else
       #endif
           return make_fixnum (FRAME_TOTAL_COLS (f));" "(lp_dp_fr_size frame 392 384)"))
    ((= fn "Fframe_native_height")
     (dp-field-match p "
         struct frame *f = decode_any_frame (frame);
       #ifdef HAVE_WINDOW_SYSTEM
         if (FRAME_WINDOW_P (f))
           return make_fixnum (FRAME_PIXEL_HEIGHT (f));
         else
       #endif
           return make_fixnum (FRAME_TOTAL_LINES (f));" "(lp_dp_fr_size frame 396 388)"))
    ((= fn "Fscroll_bar_width")
     (dp-field-match p "
         return make_fixnum (FRAME_SCROLL_BAR_AREA_WIDTH (decode_any_frame (frame)));" "(lp_dp_fr_scroll frame 512 206158430208)"))
    ((= fn "Fscroll_bar_height")
     (dp-field-match p "
         return make_fixnum (FRAME_SCROLL_BAR_AREA_HEIGHT (decode_any_frame (frame)));" "(lp_dp_fr_scroll frame 520 274877906944)"))
    ((= fn "Ffringe_width")
     (dp-field-match p "
         return make_fixnum (FRAME_TOTAL_FRINGE_WIDTH (decode_any_frame (frame)));" "(lp_dp_fr_fringe frame)"))
    ((= fn "Fframe_child_frame_border_width")
     (dp-field-match p "
         int width = FRAME_CHILD_FRAME_BORDER_WIDTH (decode_any_frame (frame));
         if (width < 0)
           return make_fixnum (FRAME_INTERNAL_BORDER_WIDTH (decode_any_frame (frame)));
         else
           return make_fixnum (FRAME_CHILD_FRAME_BORDER_WIDTH (decode_any_frame (frame)));" "(lp_dp_fr_border frame 1)"))
    ((= fn "Fframe_internal_border_width")
     (dp-field-match p "
         return make_fixnum (FRAME_INTERNAL_BORDER_WIDTH (decode_any_frame (frame)));" "(lp_dp_fr_border frame 0)"))
    ((= fn "Fframe_position")
     (dp-field-match p "
         register struct frame *f = decode_live_frame (frame);
         return Fcons (make_fixnum (f->left_pos), make_fixnum (f->top_pos));" "(lp_dp_fr_position frame)"))
    ((= fn "Fframe_window_state_change")
     (dp-field-match p "
         return FRAME_WINDOW_STATE_CHANGE (decode_live_frame (frame)) ? Qt : Qnil;" "(if (= (logand (dp_fr_num (lp_dp_fr_decode frame 1) 272) 1048576) 0) (dp_nil) (dp_true))"))
    ((= fn "Fframe_pointer_visible_p")
     (dp-field-match p "
         return decode_any_frame (frame)->pointer_invisible ? Qnil : Qt;" "(if (= (logand (dp_fr_num (lp_dp_fr_decode frame 0) 272) 4194304) 0) (dp_true) (dp_nil))"))
    ((= fn "Fframe_root_window")
     (dp-field-match p "
         Lisp_Object window;
         if (NILP (frame_or_window))
           window = SELECTED_FRAME ()->root_window;
         else if (WINDOW_VALID_P (frame_or_window))
             window = XFRAME (XWINDOW (frame_or_window)->frame)->root_window;
         else
           {
             CHECK_LIVE_FRAME (frame_or_window);
             window = XFRAME (frame_or_window)->root_window;
           }
         return window;" "(dp_fr_item (lp_dp_fr_from frame_or_window) 56)"))
    ((= fn "Fminibuffer_window")
     (dp-field-match p "
         return FRAME_MINIBUF_WINDOW (decode_live_frame (frame));" "(dp_fr_item (lp_dp_fr_decode frame 1) 80)"))
    ((= fn "Fframe_first_window")
     (dp-field-match p "
         Lisp_Object window;
         if (NILP (frame_or_window))
           window = SELECTED_FRAME ()->root_window;
         else if (WINDOW_VALID_P (frame_or_window))
           window = XFRAME (WINDOW_FRAME (XWINDOW (frame_or_window)))->root_window;
         else
           {
             CHECK_LIVE_FRAME (frame_or_window);
             window = XFRAME (frame_or_window)->root_window;
           }
         while (WINDOWP (XWINDOW (window)->contents))
           window = XWINDOW (window)->contents;
         return window;" "(lp_dp_fr_first frame_or_window)"))
    ((= fn "Fframe_selected_window")
     (dp-field-match p "
         Lisp_Object window;
         if (NILP (frame_or_window))
           window = SELECTED_FRAME ()->selected_window;
         else if (WINDOW_VALID_P (frame_or_window))
           window = XFRAME (WINDOW_FRAME (XWINDOW (frame_or_window)))->selected_window;
         else
           {
             CHECK_LIVE_FRAME (frame_or_window);
             window = XFRAME (frame_or_window)->selected_window;
           }
         return window;" "(dp_fr_item (lp_dp_fr_from frame_or_window) 64)"))
    ((= fn "Fframe_old_selected_window")
     (dp-field-match p "
         if (NILP (frame))
           frame = selected_frame;
         CHECK_LIVE_FRAME (frame);
         return XFRAME (frame)->old_selected_window;" "(dp_fr_item (lp_dp_fr_decode frame 1) 72)"))
    (else
      (require (= (get r 4) "dimension") "DEFUN: unknown frame operation")
      (let* ((off (get r 7))
             (macro (cond ((= off "368") "FRAME_COLS") ((= off "372") "FRAME_LINES")
                          ((= off "376") "FRAME_TEXT_WIDTH") ((= off "380") "FRAME_TEXT_HEIGHT")
                          ((= off "384") "FRAME_TOTAL_COLS") ((= off "388") "FRAME_TOTAL_LINES")
                          ((= off "436") "FRAME_RIGHT_DIVIDER_WIDTH") (else "FRAME_BOTTOM_DIVIDER_WIDTH"))))
        (dp-field-match p (cat3 "return make_fixnum (" macro " (decode_any_frame (frame)));")
          (cat3 "(dp_signed_index (dp_fr_num (lp_dp_fr_decode frame 0) " off "))"))))))

(defun dp-process-rules () node
  (read-all "
    (get-process fget_process 1 1 process checked none 0 name)
    (process-exit-status fprocess_exit_status 1 1 process checked none 0 process)
    (process-id fprocess_id 1 1 process checked none 0 process)
    (process-name fprocess_name 1 1 process checked name 16 process)
    (process-command fprocess_command 1 1 process checked command 24 process)
    (process-buffer fprocess_buffer 1 1 process checked buffer 56 process)
    (process-mark fprocess_mark 1 1 process checked mark 88 process)
    (process-filter fprocess_filter 1 1 process checked filter 32 process)
    (process-sentinel fprocess_sentinel 1 1 process checked sentinel 40 process)
    (process-thread fprocess_thread 1 1 process checked thread 168 process)
    (set-process-inherit-coding-system-flag fset_process_inherit_coding_system_flag 2 2 process checked none 0 process flag)
    (set-process-query-on-exit-flag fset_process_query_on_exit_flag 2 2 process checked none 0 process flag)
    (process-query-on-exit-flag fprocess_query_on_exit_flag 1 1 process checked none 0 process)
    (process-plist fprocess_plist 1 1 process checked plist 72 process)
    (set-process-plist fset_process_plist 2 2 process checked none 0 process plist)
    (process-type fprocess_type 1 1 process checked none 0 process)
    (process-list fprocess_list 0 0 process checked none 0)
    (process-coding-system fprocess_coding_system 1 1 process checked none 0 process)
    (get-buffer-process fget_buffer_process 1 1 process checked none 0 buffer)
    (process-inherit-coding-system-flag fprocess_inherit_coding_system_flag 1 1 process checked none 0 process)
    (waiting-for-user-input-p fwaiting_for_user_input_p 0 0 process checked none 0)"))

(defun dp-process-body ((fn str) (p node) (r node)) node
  (cond
    ((= fn "Fget_process")
     (dp-field-match p "if (PROCESSP (name)) return name; CHECK_STRING (name); return Fcdr (Fassoc (name, Vprocess_alist, Qnil));"
       "(lp_dp_proc_named name)"))
    ((= fn "Fprocess_exit_status")
     (dp-field-match p "CHECK_PROCESS (process); if (XPROCESS (process)->raw_status_new) update_status (XPROCESS (process)); if (CONSP (XPROCESS (process)->status)) return XCAR (XCDR (XPROCESS (process)->status)); return make_fixnum (0);"
       "(lp_dp_proc_exit (lp_dp_proc_check process))"))
    ((= fn "Fprocess_id")
     (dp-field-match p "pid_t pid; CHECK_PROCESS (process); pid = XPROCESS (process)->pid; return pid ? INT_TO_INTEGER (pid) : Qnil;"
       "(lp_dp_proc_id (lp_dp_proc_check process))"))
    ((= fn "Fset_process_inherit_coding_system_flag")
     (dp-field-match p "CHECK_PROCESS (process); XPROCESS (process)->inherit_coding_system_flag = !NILP (flag); return flag;"
       "(dp_proc_bit (lp_dp_proc_check process) 8 flag)"))
    ((= fn "Fset_process_query_on_exit_flag")
     (dp-field-match p "CHECK_PROCESS (process); XPROCESS (process)->kill_without_query = NILP (flag); return flag;"
       "(dp_proc_bit (lp_dp_proc_check process) 1 flag)"))
    ((= fn "Fprocess_query_on_exit_flag")
     (dp-field-match p "CHECK_PROCESS (process); return (XPROCESS (process)->kill_without_query ? Qnil : Qt);"
       "(if (= (logand (dp_proc_flags (lp_dp_proc_check process)) 1) 0) (dp_true) (dp_nil))"))
    ((= fn "Fset_process_plist")
     (dp-field-match p "CHECK_PROCESS (process); CHECK_LIST (plist); pset_plist (XPROCESS (process), plist); return plist;"
       "(lp_dp_proc_plist (lp_dp_proc_check process) plist)"))
    ((= fn "Fprocess_type")
     (dp-field-match p "Lisp_Object proc; proc = get_process (process); return XPROCESS (proc)->type;"
       "(dp_proc_item (lp_dp_proc_check (dp_proc_resolve process)) 80)"))
    ((= fn "Fprocess_list")
     (dp-field-match p "return Fmapcar (Qcdr, Vprocess_alist);"
       "(lp_dp_proc_registry 0 (dp_nil))"))
    ((= fn "Fprocess_coding_system")
     (dp-field-match p "CHECK_PROCESS (process); return Fcons (XPROCESS (process)->decode_coding_system, XPROCESS (process)->encode_coding_system);"
       "(lp_dp_proc_coding (lp_dp_proc_check process))"))
    ((= fn "Fget_buffer_process")
     (dp-field-match p "#ifdef subprocesses register Lisp_Object buf, tail, proc; if (NILP (buffer)) return Qnil; buf = Fget_buffer (buffer); if (NILP (buf)) return Qnil; FOR_EACH_PROCESS (tail, proc) if (EQ (XPROCESS (proc)->buffer, buf)) return proc; #endif return Qnil;"
       "(lp_dp_proc_buffer buffer)"))
    ((= fn "Fprocess_inherit_coding_system_flag")
     (dp-field-match p "#ifdef subprocesses CHECK_PROCESS (process); return XPROCESS (process)->inherit_coding_system_flag ? Qt : Qnil; #else return inherit_process_coding_system ? Qt : Qnil; #endif"
       "(if (= (logand (dp_proc_flags (lp_dp_proc_check process)) 8) 0) (dp_nil) (dp_true))"))
    ((= fn "Fwaiting_for_user_input_p")
     (dp-field-match p "#ifdef subprocesses return (waiting_for_user_input_p ? Qt : Qnil); #else return Qnil; #endif"
       "(if (= (dp_proc_waiting) 0) (dp_nil) (dp_true))"))
    (else
      (require (/= (get r 6) "none") "DEFUN: unknown process operation")
      (dp-field-match p
        (cat3 "CHECK_PROCESS (process); return XPROCESS (process)->" (get r 6) ";")
        (cat3 "(dp_proc_item (lp_dp_proc_check process) " (get r 7) ")")))))

(defun dp-process-host () str
  (let ((lines (node "")))
    (put lines "
#ifndef subprocesses
# error Lispect process bindings require subprocess support
#endif
static_assert (PVEC_PROCESS == 9 && sizeof (struct Lisp_Process) == 344);
static_assert (offsetof (struct Lisp_Process, pid) == 176 && sizeof (pid_t) == 4);
static_assert (offsetof (struct Lisp_Process, readmax) == 256 && sizeof (ptrdiff_t) == 8);
static_assert (offsetof (struct Lisp_Process, type) == 80);
static_assert (offsetof (struct Lisp_Process, status) == 96);
static_assert (offsetof (struct Lisp_Process, decode_coding_system) == 104);
static_assert (offsetof (struct Lisp_Process, encode_coding_system) == 120);
Lisp_Object dp_proc_registry (void);
Lisp_Object dp_proc_registry (void) { return Vprocess_alist; }
Lisp_Object dp_proc_resolve (Lisp_Object);
Lisp_Object dp_proc_resolve (Lisp_Object arg) { return get_process (arg); }
Lisp_Object dp_proc_refresh (Lisp_Object);
Lisp_Object dp_proc_refresh (Lisp_Object proc) { update_status (XPROCESS (proc)); return proc; }
EMACS_INT dp_proc_waiting (void);
EMACS_INT dp_proc_waiting (void) { return waiting_for_user_input_p; }
")
    (each (dp-process-rules) (lambda ((r node)) unit
      (unless (= (get r 6) "none")
        (put lines (cat4 "static_assert (offsetof (struct Lisp_Process, " (get r 6) ") == " (cat (get r 7) ");"))))))
    (join lines "\n")))

(defun dp-text-rules () node
  (read-all "
    (bool-vector-exclusive-or fbool_vector_exclusive_or 2 3 text data.c none 0 a b c)
    (bool-vector-union fbool_vector_union 2 3 text data.c none 0 a b c)
    (bool-vector-intersection fbool_vector_intersection 2 3 text data.c none 0 a b c)
    (bool-vector-set-difference fbool_vector_set_difference 2 3 text data.c none 0 a b c)
    (bool-vector-subsetp fbool_vector_subsetp 2 2 text data.c none 0 a b)
    (bool-vector-not fbool_vector_not 1 2 text data.c none 0 a b)
    (bool-vector-count-population fbool_vector_count_population 1 1 text data.c none 0 a)
    (bool-vector-count-consecutive fbool_vector_count_consecutive 3 3 text data.c none 0 a b i)
    (buffer-live-p fbuffer_live_p 1 1 text buffer.c none 0 object)
    (get-buffer fget_buffer 1 1 text buffer.c none 0 buffer_or_name)
    (buffer-name fbuffer_name 0 1 text buffer.c none 0 buffer)
    (buffer-last-name fbuffer_last_name 0 1 text buffer.c none 0 buffer)
    (buffer-file-name fbuffer_file_name 0 1 text buffer.c none 0 buffer)
    (buffer-base-buffer fbuffer_base_buffer 0 1 text buffer.c none 0 buffer)
    (buffer-modified-p fbuffer_modified_p 0 1 text buffer.c none 0 buffer)
    (buffer-modified-tick fbuffer_modified_tick 0 1 text buffer.c none 0 buffer)
    (buffer-chars-modified-tick fbuffer_chars_modified_tick 0 1 text buffer.c none 0 buffer)
    (current-buffer fcurrent_buffer 0 0 text buffer.c none 0)
    (make-marker fmake_marker 0 0 text alloc.c none 0)
    (marker-buffer fmarker_buffer 1 1 text marker.c none 0 marker)
    (marker-position fmarker_position 1 1 text marker.c none 0 marker)
    (marker-last-position fmarker_last_position 1 1 text marker.c none 0 marker)
    (set-marker fset_marker 2 3 text marker.c none 0 marker position buffer)
    (copy-marker fcopy_marker 0 2 text marker.c none 0 marker type)
    (marker-insertion-type fmarker_insertion_type 1 1 text marker.c none 0 marker)
    (set-marker-insertion-type fset_marker_insertion_type 2 2 text marker.c none 0 marker type)
    (point fpoint 0 0 text editfns.c none 0)
    (point-marker fpoint_marker 0 0 text editfns.c none 0)
    (mark-marker fmark_marker 0 0 text editfns.c none 0)
    (buffer-size fbuffer_size 0 1 text editfns.c none 0 buffer)
    (point-min fpoint_min 0 0 text editfns.c none 0)
    (point-min-marker fpoint_min_marker 0 0 text editfns.c none 0)
    (point-max fpoint_max 0 0 text editfns.c none 0)
    (point-max-marker fpoint_max_marker 0 0 text editfns.c none 0)
    (gap-position fgap_position 0 0 text editfns.c none 0)
    (gap-size fgap_size 0 0 text editfns.c none 0)
    (bobp fbobp 0 0 text editfns.c none 0)
    (eobp feobp 0 0 text editfns.c none 0)"))

(defun dp-text-body ((fn str) (p node)) node
  (cond
    ((= fn "Fbool_vector_exclusive_or")
     (dp-field-match p "
        return bool_vector_binop_driver (a, b, c, bool_vector_exclusive_or);" "(lp_dp_bits_op a b c 0)"))
    ((= fn "Fbool_vector_union")
     (dp-field-match p "
        return bool_vector_binop_driver (a, b, c, bool_vector_union);" "(lp_dp_bits_op a b c 1)"))
    ((= fn "Fbool_vector_intersection")
     (dp-field-match p "
        return bool_vector_binop_driver (a, b, c, bool_vector_intersection);" "(lp_dp_bits_op a b c 2)"))
    ((= fn "Fbool_vector_set_difference")
     (dp-field-match p "
        return bool_vector_binop_driver (a, b, c, bool_vector_set_difference);" "(lp_dp_bits_op a b c 3)"))
    ((= fn "Fbool_vector_subsetp")
     (dp-field-match p "
        return bool_vector_binop_driver (a, b, b, bool_vector_subsetp);" "(lp_dp_bits_op a b b 4)"))
    ((= fn "Fbool_vector_not")
     (dp-field-match p "
        EMACS_INT nr_bits;
        bits_word *bdata, *adata;
        ptrdiff_t i;
        CHECK_BOOL_VECTOR (a);
        nr_bits = bool_vector_size (a);
        if (NILP (b))
          b = make_uninit_bool_vector (nr_bits);
        else
          {
            CHECK_BOOL_VECTOR (b);
            if (bool_vector_size (b) != nr_bits)
              wrong_length_argument (a, b, Qnil);
          }
        bdata = bool_vector_data (b);
        adata = bool_vector_data (a);
        for (i = 0; i < nr_bits / BITS_PER_BITS_WORD; i++)
          bdata[i] = BITS_WORD_MAX & ~adata[i];
        if (nr_bits % BITS_PER_BITS_WORD)
          {
            bits_word mword = bits_word_to_host_endian (adata[i]);
            mword = ~mword;
            mword &= bool_vector_spare_mask (nr_bits);
            bdata[i] = bits_word_to_host_endian (mword);
          }
        return b;" "(lp_dp_bits_op a a b 5)"))
    ((= fn "Fbool_vector_count_population")
     (dp-field-match p "
        EMACS_INT count;
        EMACS_INT nr_bits;
        bits_word *adata;
        ptrdiff_t i, nwords;
        CHECK_BOOL_VECTOR (a);
        nr_bits = bool_vector_size (a);
        nwords = bool_vector_words (nr_bits);
        count = 0;
        adata = bool_vector_data (a);
        for (i = 0; i < nwords; i++)
          count += stdc_count_ones (adata[i]);
        return make_fixnum (count);" "(lp_dp_bits_pop a (lp_dp_bits_size a) 0 0)"))
    ((= fn "Fbool_vector_count_consecutive")
     (dp-field-match p "
        EMACS_INT count;
        EMACS_INT nr_bits;
        int offset;
        bits_word *adata;
        bits_word twiddle;
        bits_word mword;
        ptrdiff_t pos, pos0;
        ptrdiff_t nr_words;
        CHECK_BOOL_VECTOR (a);
        CHECK_FIXNAT (i);
        nr_bits = bool_vector_size (a);
        if (XFIXNAT (i) > nr_bits)
          args_out_of_range (a, i);
        adata = bool_vector_data (a);
        nr_words = bool_vector_words (nr_bits);
        pos = XFIXNAT (i) / BITS_PER_BITS_WORD;
        offset = XFIXNAT (i) % BITS_PER_BITS_WORD;
        count = 0;
        twiddle = NILP (b) ? 0 : BITS_WORD_MAX;
        if (pos < nr_words && offset != 0)
          {
            mword = bits_word_to_host_endian (adata[pos]);
            mword ^= twiddle;
            mword >>= offset;
            mword |= (bits_word) 1 << (BITS_PER_BITS_WORD - offset);
            count = stdc_trailing_zeros (mword);
            pos++;
            if (count + offset < BITS_PER_BITS_WORD)
              return make_fixnum (count);
          }
        pos0 = pos;
        while (pos < nr_words && adata[pos] == twiddle)
          pos++;
        count += (pos - pos0) * BITS_PER_BITS_WORD;
        if (pos < nr_words)
          {
            mword = bits_word_to_host_endian (adata[pos]);
            mword ^= twiddle;
            count += stdc_trailing_zeros (mword);
          }
        else if (nr_bits % BITS_PER_BITS_WORD != 0)
          {
            count -= BITS_PER_BITS_WORD - nr_bits % BITS_PER_BITS_WORD;
          }
        return make_fixnum (count);" "(lp_dp_bits_consecutive a b i)"))
    ((= fn "Fbuffer_live_p")
     (dp-field-match p "return ((BUFFERP (object) && BUFFER_LIVE_P (XBUFFER (object))) ? Qt : Qnil);"
       "(lp_dp_buf_live object)"))
    ((= fn "Fget_buffer")
     (dp-field-match p "if (BUFFERP (buffer_or_name)) return buffer_or_name; CHECK_STRING (buffer_or_name); return Fcdr (assoc_ignore_text_properties (buffer_or_name, Vbuffer_alist));"
       "(lp_dp_buf_lookup buffer_or_name)"))
    ((= fn "Fbuffer_name")
     (dp-field-match p "return BVAR (decode_buffer (buffer), name);"
       "(dp_buf_item (lp_dp_buf_decode buffer) 8)"))
    ((= fn "Fbuffer_last_name")
     (dp-field-match p "return BVAR (decode_buffer (buffer), last_name);"
       "(dp_buf_item (lp_dp_buf_decode buffer) 16)"))
    ((= fn "Fbuffer_file_name")
     (dp-field-match p "return BVAR (decode_buffer (buffer), filename);"
       "(dp_buf_item (lp_dp_buf_decode buffer) 24)"))
    ((= fn "Fbuffer_base_buffer")
     (dp-field-match p "struct buffer *base = decode_buffer (buffer)->base_buffer; return base ? (XSETBUFFER (buffer, base), buffer) : Qnil;"
       "(dp_buf_parent (lp_dp_buf_decode buffer))"))
    ((= fn "Fbuffer_modified_p")
     (dp-field-match p "struct buffer *buf = decode_buffer (buffer); if (BUF_SAVE_MODIFF (buf) < BUF_MODIFF (buf)) { if (BUF_AUTOSAVE_MODIFF (buf) == BUF_MODIFF (buf)) return Qautosaved; else return Qt; } else return Qnil;"
       "(lp_dp_buf_modified (lp_dp_buf_decode buffer))"))
    ((= fn "Fbuffer_modified_tick")
     (dp-field-match p "return modiff_to_integer (BUF_MODIFF (decode_buffer (buffer)));"
       "(dp_signed_index (dp_buf_text (lp_dp_buf_decode buffer) 48))"))
    ((= fn "Fbuffer_chars_modified_tick")
     (dp-field-match p "return modiff_to_integer (BUF_CHARS_MODIFF (decode_buffer (buffer)));"
       "(dp_signed_index (dp_buf_text (lp_dp_buf_decode buffer) 56))"))
    ((= fn "Fcurrent_buffer")
     (dp-field-match p "register Lisp_Object buf; XSETBUFFER (buf, current_buffer); return buf;"
       "(dp_buf_current)"))
    ((= fn "Fmake_marker")
     (dp-field-match p "
        struct Lisp_Marker *p = ALLOCATE_PLAIN_PSEUDOVECTOR (struct Lisp_Marker,
                                                             PVEC_MARKER);
        p->buffer = 0;
        p->bytepos = 0;
        p->charpos = 0;
        p->next = NULL;
        p->insertion_type = 0;
        p->need_adjustment = 0;
        return make_lisp_ptr (p, Lisp_Vectorlike);"
       "(lp_dp_pv_new 5 0 5 3)"))
    ((= fn "Fset_marker")
     (dp-field-match p "return set_marker_internal (marker, position, buffer, false);"
       "(lp_dp_mk_move marker position buffer 0)"))
    ((= fn "Fmarker_buffer")
     (dp-field-match p "register Lisp_Object buf; CHECK_MARKER (marker); if (XMARKER (marker)->buffer) { XSETBUFFER (buf, XMARKER (marker)->buffer); eassert (BUFFER_LIVE_P (XBUFFER (buf))); return buf; } return Qnil;"
       "(lp_dp_mk_buffer (lp_dp_mk_check marker))"))
    ((= fn "Fmarker_position")
     (dp-field-match p "CHECK_MARKER (marker); if (XMARKER (marker)->buffer) return make_fixnum (XMARKER (marker)->charpos); return Qnil;"
       "(lp_dp_mk_position marker)"))
    ((= fn "Fmarker_last_position")
     (dp-field-match p "CHECK_MARKER (marker); return make_fixnum (XMARKER (marker)->charpos);"
       "(dp_signed_index (dp_mk_position (lp_dp_mk_check marker)))"))
    ((= fn "Fcopy_marker")
     (dp-field-match p "register Lisp_Object new; if (!NILP (marker)) CHECK_TYPE (FIXNUMP (marker) || MARKERP (marker), Qinteger_or_marker_p, marker); new = Fmake_marker (); Fset_marker (new, marker, (MARKERP (marker) ? Fmarker_buffer (marker) : Qnil)); XMARKER (new)->insertion_type = !NILP (type); return new;"
       "(lp_dp_mk_copy marker type)"))
    ((= fn "Fmarker_insertion_type")
     (dp-field-match p "CHECK_MARKER (marker); return XMARKER (marker)->insertion_type ? Qt : Qnil;"
       "(if (= (dp_mk_type (lp_dp_mk_check marker)) 0) (dp_nil) (dp_true))"))
    ((= fn "Fset_marker_insertion_type")
     (dp-field-match p "CHECK_MARKER (marker); XMARKER (marker)->insertion_type = ! NILP (type); return type;"
       "(dp_mk_set (lp_dp_mk_check marker) type)"))
    ((= fn "Fpoint")
     (dp-field-match p "Lisp_Object temp; XSETFASTINT (temp, PT); return temp;"
       "(dp_signed_index (dp_buf_num (dp_buf_current) 768))"))
    ((= fn "Fpoint_marker")
     (dp-field-match p "return build_marker (current_buffer, PT, PT_BYTE);"
       "(lp_dp_buf_marker (dp_buf_current) 768)"))
    ((= fn "Fmark_marker")
     (dp-field-match p "return BVAR (current_buffer, mark);"
       "(dp_buf_item (dp_buf_current) 72)"))
    ((= fn "Fbuffer_size")
     (dp-field-match p "if (NILP (buffer)) return make_fixnum (Z - BEG); else { CHECK_BUFFER (buffer); return make_fixnum (BUF_Z (XBUFFER (buffer)) - BUF_BEG (XBUFFER (buffer))); }"
       "(dp_signed_index (- (dp_buf_text (lp_dp_buf_decode buffer) 16) 1))"))
    ((= fn "Fpoint_min")
     (dp-field-match p "Lisp_Object temp; XSETFASTINT (temp, BEGV); return temp;"
       "(dp_signed_index (dp_buf_num (dp_buf_current) 784))"))
    ((= fn "Fpoint_min_marker")
     (dp-field-match p "return build_marker (current_buffer, BEGV, BEGV_BYTE);"
       "(lp_dp_buf_marker (dp_buf_current) 784)"))
    ((= fn "Fpoint_max")
     (dp-field-match p "Lisp_Object temp; XSETFASTINT (temp, ZV); return temp;"
       "(dp_signed_index (dp_buf_num (dp_buf_current) 800))"))
    ((= fn "Fpoint_max_marker")
     (dp-field-match p "return build_marker (current_buffer, ZV, ZV_BYTE);"
       "(lp_dp_buf_marker (dp_buf_current) 800)"))
    ((= fn "Fgap_position")
     (dp-field-match p "Lisp_Object temp; XSETFASTINT (temp, GPT); return temp;"
       "(dp_signed_index (dp_buf_text (dp_buf_current) 8))"))
    ((= fn "Fgap_size")
     (dp-field-match p "Lisp_Object temp; XSETFASTINT (temp, GAP_SIZE); return temp;"
       "(dp_signed_index (dp_buf_text (dp_buf_current) 40))"))
    ((= fn "Fbobp")
     (dp-field-match p "if (PT == BEGV) return Qt; return Qnil;"
       "(lp_dp_buf_at (dp_buf_current) 784)"))
    ((= fn "Feobp")
     (dp-field-match p "if (PT == ZV) return Qt; return Qnil;"
       "(lp_dp_buf_at (dp_buf_current) 800)"))
    (else (require false "DEFUN: unknown text operation") (node ""))))

(defun dp-buffer-helpers ((src str)) str
  (let* ((a (cc-find src "\nstatic Lisp_Object\nassoc_ignore_text_properties (" 0))
         (b (cc-find src "\nDEFUN (\"get-buffer\"," a)))
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      static Lisp_Object assoc_ignore_text_properties (Lisp_Object key, Lisp_Object list)
      {
        Lisp_Object tail;
        for (tail = list; CONSP (tail); tail = XCDR (tail))
          {
            Lisp_Object elt = XCAR (tail);
            if (!NILP (Fstring_equal (Fcar (elt), key))) return elt;
          }
        return Qnil;
      }") " ")) "DEFUN: unsupported buffer name search")
    (cat (slice src 0 a) (slice src b (bytes src)))))

(defun dp-field-index () node
  (let ((index (node "")))
    (each (dp-text-rules) (lambda ((r node)) unit
      (push! index (one (head r) r))
      (push! index (one (cat "lp_dp_export_" (get r 1)) r))))
    (each (dp-process-rules) (lambda ((r node)) unit
      (push! index (one (head r) r))
      (push! index (one (cat "lp_dp_export_" (get r 1)) r))))
    (each (dp-frame-rules) (lambda ((r node)) unit
      (push! index (one (head r) r))
      (push! index (one (cat "lp_dp_export_" (get r 1)) r))))
    (each (dp-window-rules) (lambda ((r node)) unit
      (push! index (one (head r) r))
      (push! index (one (cat "lp_dp_export_" (get r 1)) r))))
    index))

(defun dp-field-signature ((r node)) str
  (let ((args (node "(")))
    (fold (i 8 (size r)) (n 0) (push! args (iv-binding (get r i) (node "item"))) 0)
    (iv-text args)))

(defun dp-field-match ((p node) (pattern str) (expr str)) node
  (require (= (join p " ") (join (cc-tokens pattern) " ")) "DEFUN: unsupported field operation")
  (at (read-all expr) 0))

(defun dp-window-body ((fn str) (p node) (r node)) node
  (cond
    ((= (get r 4) "text") (dp-text-body fn p))
    ((= (get r 4) "process") (dp-process-body fn p r))
    ((or (= (get r 4) "frame") (= (get r 4) "dimension")) (dp-frame-body fn p r))
    ((= fn "Fwindowp")
     (dp-field-match p "return WINDOWP (object) ? Qt : Qnil;" "(if (/= (lp_dp_windowp object) 0) (dp_true) (dp_nil))"))
    ((= fn "Fwindow_valid_p")
     (dp-field-match p "return WINDOW_VALID_P (object) ? Qt : Qnil;" "(lp_dp_win_predicate object 1)"))
    ((= fn "Fwindow_live_p")
     (dp-field-match p "return WINDOW_LIVE_P (object) ? Qt : Qnil;" "(lp_dp_win_predicate object 2)"))
    ((= fn "Fwindow_minibuffer_p")
     (dp-field-match p "return MINI_WINDOW_P (decode_valid_window (window)) ? Qt : Qnil;" "(lp_dp_win_mini window)"))
    ((= fn "Fselected_window")
     (dp-field-match p "return selected_window;" "(dp_win_selected 0)"))
    ((= fn "Fold_selected_window")
     (dp-field-match p "return old_selected_window;" "(dp_win_selected 1)"))
    ((= fn "Fwindow_buffer")
     (dp-field-match p "struct window *w = decode_any_window (window); return WINDOW_LEAF_P (w) ? w->contents : Qnil;" "(lp_dp_win_child window 0)"))
    ((= fn "Fwindow_top_child")
     (dp-field-match p "struct window *w = decode_valid_window (window); return WINDOW_VERTICAL_COMBINATION_P (w) ? w->contents : Qnil;" "(lp_dp_win_child window 1)"))
    ((= fn "Fwindow_left_child")
     (dp-field-match p "struct window *w = decode_valid_window (window); return WINDOW_HORIZONTAL_COMBINATION_P (w) ? w->contents : Qnil;" "(lp_dp_win_child window 2)"))
    ((= fn "Fwindow_normal_size")
     (dp-field-match p "struct window *w = decode_valid_window (window); return NILP (horizontal) ? w->normal_lines : w->normal_cols;" "(lp_dp_win_normal window horizontal)"))
    ((= fn "Fwindow_parameter")
     (dp-field-match p "struct window *w = decode_any_window (window); return window_parameter (w, parameter);" "(lp_dp_win_parameter window parameter)"))
    ((= fn "Fwindow_configuration_p")
     (dp-field-match p "return WINDOW_CONFIGURATIONP (object) ? Qt : Qnil;" "(if (/= (lp_dp_window_configurationp object) 0) (dp_true) (dp_nil))"))
    (else
     (let* ((op (get r 4)) (mode (get r 5)) (field (get r 6)) (offset (get r 7))
            (receiver (cat3 "decode_" mode "_window (window)"))
            (ref (cat3 receiver "->" field))
            (checked (cat3 "(lp_dp_win_decode window " (if (= mode "live") "2" "1") ")"))
            (item (cat4 "(dp_win_item " checked " " (cat offset ")"))))
       (cond
         ((= op "write")
          (let ((arg0 (get r 9)))
            (dp-field-match p
              (cat4 "wset_" field " (" (cat4 receiver ", " arg0 (cat3 "); return " arg0 ";")))
              (cat4 "(dp_win_store " checked " " (cat4 offset " " arg0 ")")))))
         ((= op "item") (dp-field-match p (cat3 "return " ref ";") item))
         ((= op "copy") (dp-field-match p (cat3 "return Fcopy_alist (" ref ");")
                             (cat3 "(lp_dp_copy_alist " item ")")))
         ((= op "marker") (dp-field-match p (cat3 "return Fmarker_position (" ref ");")
                               (cat3 "(dp_win_marker " item ")")))
         (else
          (require (or (= op "number") (= op "wrapped")) "DEFUN: unknown window field type")
          (dp-field-match p (if (= op "wrapped") (cat3 "return (make_fixnum (" ref "));")
                                (cat3 "return make_fixnum (" ref ");"))
            (cat4 "(dp_signed_index (dp_win_number " checked " " (cat offset "))")))))))))

(defun dp-window-host ((s str)) str
  (let ((lines (node "")))
    (put lines (cc-replace s "static Lisp_Object old_selected_window;" "Lisp_Object old_selected_window;"))
    (put lines "static_assert (PVEC_WINDOW == 11 && PVEC_BUFFER == 13);
static_assert (offsetof (struct window, contents) == 80);
static_assert (offsetof (struct window, normal_lines) == 40 && offsetof (struct window, normal_cols) == 48);
static_assert (offsetof (struct window, current_matrix) == 224 && offsetof (struct window, window_end_vpos) == 512);
static_assert (sizeof (struct window) >= 520);
EMACS_INT dp_win_error (EMACS_INT, Lisp_Object);
EMACS_INT dp_win_error (EMACS_INT mode, Lisp_Object x)
{
  wrong_type_argument (mode == 0 ? Qwindowp : mode == 1 ? Qwindow_valid_p : Qwindow_live_p, x);
}")
    (each (dp-window-rules) (lambda ((r node)) unit
      (unless (or (= (get r 4) "custom") (= (get r 4) "write") (= (get r 4) "frame"))
        (let* ((field (get r 6)) (offset (get r 7))
               (width (if (and (>= (pos (at r 7)) 260) (<= (pos (at r 7)) 296)) "4" "8")))
          (put lines (cat4 "static_assert (offsetof (struct window, " field ") == " (cat offset ");")))
          (put lines (cat4 "static_assert (sizeof (((struct window *) 0)->" field ") == " (cat width ");")))))))
    (join lines "\n")))

(defun dp-files () node
  (let ((text-rules (dp-text-rules)) (files (read-all "
    (data.c eq null consp atom listp nlistp bare-symbol-p symbol-with-pos-p symbolp
     vectorp recordp stringp multibyte-string-p char-table-p vector-or-char-table-p
     bool-vector-p arrayp sequencep bufferp markerp user-ptrp subrp closurep
     byte-code-function-p interpreted-function-p module-function-p char-or-string-p
     integerp integer-or-marker-p numberp number-or-marker-p floatp threadp mutexp
     condition-variable-p car car-safe cdr cdr-safe setcar setcdr symbol-name remove-pos-from-symbol aref)
    (fns.c identity length safe-length length< length> length= proper-list-p string-bytes string-equal compare-strings string-lessp
     copy-sequence copy-alist substring substring-no-properties take ntake nthcdr nth elt memq assq rassq delq hash-table-p)
    (charset.c charsetp map-charset-chars)
    (chartab.c make-char-table char-table-subtype char-table-parent set-char-table-parent
     char-table-extra-slot set-char-table-extra-slot char-table-range set-char-table-range optimize-char-table map-char-table
     unicode-property-table-internal get-unicode-property-internal put-unicode-property-internal)
    (casetab.c case-table-p current-case-table standard-case-table set-case-table set-standard-case-table)
    (casefiddle.c upcase downcase capitalize upcase-initials)
    (buffer.c)
    (alloc.c make-bool-vector bool-vector cons list make-list make-record record make-vector vector)
    (marker.c)
    (editfns.c)
    (window.c)
    (frame.c)
    (character.c characterp unibyte-char-to-multibyte multibyte-char-to-unibyte)
    (process.c processp)
    (lread.c obarrayp)
    (treesit.c treesit-parser-p treesit-node-p treesit-compiled-query-p)")))
    (each files (lambda ((file node)) unit
      (each text-rules (lambda ((row node)) unit
        (when (= (head file) (get row 5)) (put file (head row)))))
      (when (= (head file) "buffer.c") (put file "overlayp"))
      (when (= (head file) "process.c")
        (each (dp-process-rules) (lambda ((row node)) unit (put file (head row)))))
      (when (= (head file) "frame.c")
        (each (dp-frame-rules) (lambda ((row node)) unit (put file (head row)))))
      (when (= (head file) "window.c")
        (each (dp-window-rules) (lambda ((row node)) unit (put file (head row)))))))
    files))

(defun dp-kinds () node
  (read-all "
    (recordp PVEC_RECORD) (char_table_p PVEC_CHAR_TABLE) (bool_vector_p PVEC_BOOL_VECTOR)
    (bufferp PVEC_BUFFER) (markerp PVEC_MARKER) (user_ptrp PVEC_USER_PTR)
    (subrp PVEC_SUBR) (closurep PVEC_CLOSURE) (module_functionp PVEC_MODULE_FUNCTION)
    (threadp PVEC_THREAD) (mutexp PVEC_MUTEX) (condvarp PVEC_CONDVAR)
    (hash_table_p PVEC_HASH_TABLE) (overlayp PVEC_OVERLAY) (windowp PVEC_WINDOW)
    (window_configurationp PVEC_WINDOW_CONFIGURATION) (processp PVEC_PROCESS)
    (obarrayp PVEC_OBARRAY) (symbol_with_pos_p PVEC_SYMBOL_WITH_POS)
    (bignump PVEC_BIGNUM) (ts_parserp PVEC_TS_PARSER) (ts_nodep PVEC_TS_NODE)
    (ts_compiled_query_p PVEC_TS_COMPILED_QUERY)"))

(defun dp-values ((lh str)) node
  (let ((p (cc-tokens (cc-between lh "enum pvec_type\n{" "PVEC_TAG_MAX ="))) (out (node "")))
    (while (< (pos p) (size p))
      (let ((name (cc-take p)))
        (require (begins name "PVEC_") "DEFUN: unexpected enum member")
        (cc-expect p ",")
        (push! out (one (lower name) (iv-num (size out))))))
    out))

(defun dp-specs () node
  (read-all "
    (dp_buf_current item) (dp_buf_autosaved item) (dp_buf_registry item)
    (dp_buf_item item item i64) (dp_buf_num i64 item i64) (dp_buf_parent item item)
    (dp_buf_text i64 item i64)
    (dp_mk_attached i64 item) (dp_mk_position i64 item) (dp_mk_type i64 item)
    (dp_mk_set item item item) (dp_pv_allocate item i64 i64 i64) (dp_record_error never i64)
    (dp_cons_room i64) (dp_cons_run item item item i64)
    (dp_loop_op i64 item) (dp_loop_lexical i64 item)
    (dp_loop_apply i64 item item i64 i64 i64 i64 i64)
    (dp_loop_collect i64 item item i64 i64 i64 i64 item item)
    (dp_pool_present i64 i64) (dp_pool_next i64 i64) (dp_pool_hint i64)
    (dp_bits_new item i64 i64 i64) (dp_bits_fill item item i64 item)
    (dp_bits_read i64 item i64 i64) (dp_bits_write item item i64 i64 i64)
    (dp_bits_combine i64 i64 i64 i64) (dp_bits_ones i64 i64) (dp_bits_run i64 i64 i64 i64)
    (dp_bits_wrong never item item item)
    (dp_vec_storage item i64 i64 i64 i64) (dp_vec_empty item) (dp_vec_oom never)
    (dp_vec_init item i64 item item i64) (dp_mk_byte i64 item)
    (dp_mk_convert i64 item i64) (dp_mk_error never)
    (dp_mk_head item item) (dp_mk_next item item)
    (dp_mk_cut item item item item) (dp_mk_place item item item i64 i64)
    (dp_buf_matches i64 item item)
    (dp_proc_registry item) (dp_proc_resolve item item) (dp_proc_refresh item item)
    (dp_proc_waiting i64) (dp_proc_buffer item item) (dp_proc_item item item i64)
    (dp_proc_flags i64 item) (dp_proc_bit item item i64 item) (dp_proc_pid i64 item)
    (dp_proc_store item item item)
    (dp_fr_global item i64) (dp_fr_symbol item i64) (dp_fr_error never i64 item)
    (dp_fr_item item item i64) (dp_fr_num i64 item i64) (dp_fr_live i64 item)
    (dp_win_item item item i64) (dp_win_number i64 item i64)
    (dp_win_store item item i64 item) (dp_win_error never i64 item)
    (dp_win_marker item item) (dp_win_selected item i64)
    (dp_tag i64 item) (dp_header i64 item) (dp_bytes i64 item) (dp_fix i64 item)
    (dp_prefix16 i64 item item i64 i64)
    (dp_bad_byte never i64) (dp_ct_purpose item) (dp_ct_standard item)
    (dp_ct_publish item item item item item i64)
    (dp_ct_capacity item item) (dp_ct_allocate item item item i64)
    (dp_ct_type item item) (dp_ct_parent item item) (dp_ct_attach item item item)
    (dp_ct_cycle never) (dp_ct_access item item i64 item i64)
    (dp_ct_corrupt never) (dp_ct_unicode item) (dp_ct_root item item i64) (dp_ct_write item item i64 item)
    (dp_sub_info i64 item) (dp_sub_get item item i64) (dp_ascii_get item item i64)
    (dp_sub_new item i64 i64 item i64) (dp_sub_write item item i64 item i64)
    (dp_ct_bad_range never) (dp_ct_bad_query never)
    (dp_cs_lookup i64 item) (dp_cs_min i64 i64) (dp_cs_max i64 i64)
    (dp_cs_dispatch item item item i64 i64 i64) (dp_cs_encode i64 i64 i64)
    (dp_uc_registry item) (dp_uc_load item item) (dp_uc_append item item item)
    (dp_uc_bad_table never) (dp_uc_bad_value never item)
    (dp_ct_eq_symbol item) (dp_ct_equal item item item) (dp_ct_invoke item item item item)
    (dp_ct_map item item item i64) (dp_ct_each item item item) (dp_case_table item i64)
    (dp_case_multi i64) (dp_case_word i64 i64) (dp_case_new item i64 i64)
    (dp_case_put i64 item i64 i64) (dp_case_overflow never)
    (dp_case_write item item item i64 i64) (dp_name item item) (dp_equal_data i64 item item i64 i64)
    (dp_symbol item item) (dp_code item item) (dp_positions i64)
    (dp_first item item) (dp_rest item item) (dp_new_cons item item)
    (dp_new_pair item item item) (dp_clone_slots item item i64)
    (dp_clone_bits item item i64 i64)
    (dp_clone_text item item i64 i64 i64)
    (dp_slice_vector item item i64 i64) (dp_slice_text item item i64 i64 i64 i64 i64)
    (dp_signed_index item i64)
    (dp_subrange never item item item)
    (dp_set_first item item item) (dp_set_rest item item item)
    (dp_chars i64 item) (dp_bool_size i64 item) (dp_bad_length never i64 item)
    (dp_range never item item) (dp_bad_index never i64 item)
    (dp_remainder i64 i64 i64) (dp_big_index i64 item i64)
    (dp_pos_match i64 item) (dp_pos_char i64) (dp_pos_byte i64)
    (dp_pos_save i64 item i64 i64)
    (dp_byte i64 item i64) (dp_byte_offset i64 item i64) (dp_bit i64 item i64)
    (dp_char_entry item item i64) (dp_vector_entry item item i64)
    (dp_length item i64) (dp_poll i64) (dp_cycle never item)
    (dp_invalid never) (dp_bad_list never item) (dp_bad_cons never item)
    (dp_rest_marker item) (dp_quote_marker item)
    (dp_invoke_marker item) (dp_args_marker item)
    (dp_optional_marker item) (dp_called_marker item) (dp_any_marker item)
    (dp_function_marker item) (dp_lambda_marker item)
    (dp_command_marker item) (dp_list_marker item)
    (dp_inner_table item) (dp_inner_lookup item item item) (dp_native_p item item)
    (dp_nil item) (dp_true item)"))

(defun dp-macros () node
  (let ((env (node "")))
    (each (cc-tokens "CONSP NILP BARE_SYMBOL_P SYMBOL_WITH_POS_P SYMBOLP VECTORP RECORDP STRINGP
      STRING_MULTIBYTE CHAR_TABLE_P BOOL_VECTOR_P ARRAYP BUFFERP MARKERP USER_PTRP SUBRP
      CLOSUREP MODULE_FUNCTIONP CHARACTERP INTEGERP NUMBERP FLOATP THREADP MUTEXP CONDVARP
      CAR CDR CAR_SAFE CDR_SAFE HASH_TABLE_P OVERLAYP WINDOWP WINDOW_CONFIGURATIONP
      PROCESSP OBARRAYP TS_PARSERP TS_NODEP TS_COMPILED_QUERY_P EQ AREF")
      (lambda ((key node)) unit
        (let ((name (tag key)))
          (push! env (two (cat ".call." name) (node (cat "lp_dp_" (lower name)))
                       (iv-num (if (or (= name "EQ") (= name "AREF")) 2 1)))))))
    (push! env (two ".call.XSYMBOL_WITH_POS_SYM" (node "dp_symbol") (iv-num 1)))
    (push! env (one "Qt" (one "(" (node "dp_true"))))
    (push! env (one "Qnil" (one "(" (node "dp_nil"))))
    (push! env (one "CLOSURE_CODE" (iv-num 1))) env))

(defun dp-body ((p node) (env node)) node
  (if (= (cc-look p) "CHECK_CONS")
    (progn
      (cc-take p) (cc-expect p "(")
      (let ((cell (cc-take p)))
        (cc-expect p ")") (cc-expect p ";")
        (let ((op (cc-take p)))
          (require (or (= op "XSETCAR") (= op "XSETCDR")) "DEFUN: expected cell mutation")
          (cc-expect p "(") (cc-expect p cell) (cc-expect p ",")
          (let ((value (cc-take p)))
            (cc-expect p ")") (cc-expect p ";") (cc-expect p "return")
            (cc-expect p value) (cc-expect p ";")
            (require (= (cc-look p) "") "DEFUN: trailing mutation")
            (iv-bin (cat "lp_dp_" (lower op)) (at (lookup env cell) 0) (at (lookup env value) 0))))))
    (let ((stmts (node "block")))
      (while (< (pos p) (size p)) (push! stmts (cc-stmt p)))
      (cc-block env stmts 0 (node "") 0))))

; The same one-entry cache serves both directions. Keep its GC root in
; fns.c and the two numeric positions in the Lispect ABI module.
(defun dp-position-pattern ((by-byte bool)) str
  (let ((parts (node "")) (index (if by-byte "byte_index" "char_index")))
    (put parts (if by-byte
      "ptrdiff_t string_byte_to_char (Lisp_Object string, ptrdiff_t byte_index) { ptrdiff_t i, i_byte;"
      "ptrdiff_t string_char_to_byte (Lisp_Object string, ptrdiff_t char_index) { ptrdiff_t i_byte;"))
    (put parts "ptrdiff_t best_below, best_below_byte;
      ptrdiff_t best_above, best_above_byte;
      best_below = best_below_byte = 0;
      best_above = SCHARS (string); best_above_byte = SBYTES (string);
      if (best_above == best_above_byte) return")
    (put parts index)
    (put parts "; if (BASE_EQ (string, string_char_byte_cache_string)) {")
    (put parts (if by-byte "if (string_char_byte_cache_bytepos < byte_index)"
                          "if (string_char_byte_cache_charpos < char_index)"))
    (put parts "{ best_below = string_char_byte_cache_charpos;
      best_below_byte = string_char_byte_cache_bytepos; }
      else { best_above = string_char_byte_cache_charpos;
      best_above_byte = string_char_byte_cache_bytepos; } }")
    (put parts (if by-byte "if (byte_index - best_below_byte < best_above_byte - byte_index)"
                          "if (char_index - best_below < best_above - char_index)"))
    (put parts "{ unsigned char *p = SDATA (string) + best_below_byte;")
    (put parts (if by-byte "unsigned char *pend = SDATA (string) + byte_index; while (p < pend)"
                          "while (best_below < char_index)"))
    (put parts "{ p += BYTES_BY_CHAR_HEAD (*p); best_below++; }")
    (when by-byte (put parts "i = best_below;"))
    (put parts "i_byte = p - SDATA (string); }
      else { unsigned char *p = SDATA (string) + best_above_byte;")
    (put parts (if by-byte "unsigned char *pbeg = SDATA (string) + byte_index; while (p > pbeg)"
                          "while (best_above > char_index)"))
    (put parts "{ p--; while (!CHAR_HEAD_P (*p)) p--; best_above--; }")
    (when by-byte (put parts "i = best_above;"))
    (put parts "i_byte = p - SDATA (string); }
      string_char_byte_cache_bytepos = i_byte; string_char_byte_cache_charpos =")
    (put parts (if by-byte "i" index))
    (put parts "; string_char_byte_cache_string = string; return")
    (put parts (if by-byte "i" "i_byte"))
    (put parts "; }")
    (join parts " ")))

(defun dp-position-helpers ((s str) (out node)) str
  (let* ((a (cc-find s "\nstatic Lisp_Object string_char_byte_cache_string;" 0))
         (b (cc-find s "\nptrdiff_t\nstring_char_to_byte (" a))
         (c (cc-find s "\nptrdiff_t\nstring_byte_to_char (" b))
         (d (+ 2 (cc-find s "\n}" c))))
    (require (= (join (cc-tokens (slice s a b)) " ")
                (join (cc-tokens "static Lisp_Object string_char_byte_cache_string;
                  static ptrdiff_t string_char_byte_cache_charpos;
                  static ptrdiff_t string_char_byte_cache_bytepos;") " "))
             "DEFUN: unsupported string position cache")
    (require (= (join (cc-tokens (slice s b c)) " ")
                (join (cc-tokens (dp-position-pattern false)) " "))
             "DEFUN: unsupported string_char_to_byte")
    (require (= (join (cc-tokens (slice s c d)) " ")
                (join (cc-tokens (dp-position-pattern true)) " "))
             "DEFUN: unsupported string_byte_to_char")
    (cc-find s "staticpro (&string_char_byte_cache_string);" d)
    (put out "(defun lp_dp_string_char_to_byte ((s item) (index i64)) i64 (lp_dp_position s index 0))")
    (put out "(defun lp_dp_string_byte_to_char ((s item) (index i64)) i64 (lp_dp_position s index 1))")
    (cat3 (slice s 0 a) "\nLisp_Object string_char_byte_cache_string;" (slice s d (bytes s)))))

; Translate the list helpers only when their cutoff, stopping condition
; and error arguments match the routines that the checked walker models.
(defun dp-length-helpers ((s str) (out node)) str
  (let* ((a (cc-find s "\nptrdiff_t\nlist_length (" 0))
         (b (+ 2 (cc-find s "\n}" a)))
         (c (cc-find s "\nstatic inline\nEMACS_INT length_internal (" b))
         (d (+ 2 (cc-find s "\n}" c))))
    (require (= (join (cc-tokens (slice s a b)) " ")
                (join (cc-tokens "ptrdiff_t list_length (Lisp_Object list) {
                  ptrdiff_t i = 0; FOR_EACH_TAIL (list) i++; CHECK_LIST_END (list, list); return i; }") " "))
             "DEFUN: unsupported list_length")
    (require (= (join (cc-tokens (slice s c d)) " ")
                (join (cc-tokens "static inline EMACS_INT length_internal (Lisp_Object sequence, int len) {
                  if (len < 0xffff) while (CONSP (sequence)) {
                    if (--len <= 0) return -1; sequence = XCDR (sequence); }
                  else FOR_EACH_TAIL (sequence) if (--len <= 0) return -1; return len; }") " "))
             "DEFUN: unsupported length_internal")
    (put out "(defun lp_dp_list_length ((list item)) i64 (dp_fix (lp_dp_walk 5 (dp_nil) list list list 2 0)))")
    (cat3 (slice s 0 a) (slice s b c) (slice s d (bytes s)))))

(defun dp-length-body ((fn str) (p node)) node
  (cond
    ((= fn "Flength")
     (require (= (join p " ") (join (cc-tokens "EMACS_INT val;
        if (STRINGP (sequence)) val = SCHARS (sequence);
        else if (CONSP (sequence)) val = list_length (sequence);
        else if (NILP (sequence)) val = 0;
        else if (VECTORP (sequence)) val = ASIZE (sequence);
        else if (CHAR_TABLE_P (sequence)) val = MAX_CHAR + 1;
        else if (BOOL_VECTOR_P (sequence)) val = bool_vector_size (sequence);
        else if (CLOSUREP (sequence) || RECORDP (sequence)) val = PVSIZE (sequence);
        else wrong_type_argument (Qsequencep, sequence); return make_fixnum (val);") " "))
       "DEFUN: unsupported sequence length")
     (at (read-all "(dp_length (lp_dp_size sequence))") 0))
    ((= fn "Fstring_bytes")
     (require (= (join p " ") (join (cc-tokens "CHECK_STRING (string); return make_fixnum (SBYTES (string));") " "))
              "DEFUN: unsupported string byte count")
     (at (read-all "(lp_dp_string_bytes string)") 0))
    (else
     (let* ((op (cond ((= fn "Flength_less") 0) ((= fn "Flength_greater") 1) (else 2)))
            (expected (cat4 "CHECK_FIXNUM (length); EMACS_INT len = XFIXNUM (length); "
              (if (= op 2) "if (len < 0) return Qnil;" "")
              "if (CONSP (sequence)) return length_internal (sequence, len"
              (cat4 (if (= op 0) "" "+ 1") ") == "
                (cond ((= op 0) "-1 ? Qnil : Qt;") ((= op 1) "-1 ? Qt : Qnil;") (else "1 ? Qt : Qnil;"))
                (cat3 "else return XFIXNUM (Flength (sequence)) "
                      (cond ((= op 0) "<") ((= op 1) ">") (else "==")) " len ? Qt : Qnil;")))))
       (require (= (join p " ") (join (cc-tokens expected) " ")) "DEFUN: unsupported length comparison")
       (at (read-all (cat3 "(lp_dp_compare_length sequence length " (decimal op) ")")) 0)))))

(defun dp-take-body ((fn str) (p node)) node
  (let* ((copying (= fn "Ftake"))
         (prefix "EMACS_INT m;
           if (FIXNUMP (n)) { m = XFIXNUM (n); if (m <= 0) return Qnil; }
           else if (BIGNUMP (n)) {
             if (mpz_sgn (*xbignum_val (n)) < 0) return Qnil;
             m = MOST_POSITIVE_FIXNUM;
           } else wrong_type_argument (Qintegerp, n);
           CHECK_LIST (list);")
         (body (if copying
           "if (NILP (list)) return Qnil;
            Lisp_Object ret = Fcons (XCAR (list), Qnil);
            Lisp_Object prev = ret;
            m--; list = XCDR (list);
            while (m > 0 && CONSP (list)) {
              Lisp_Object p = Fcons (XCAR (list), Qnil);
              XSETCDR (prev, p); prev = p; m--; list = XCDR (list);
            }
            if (m > 0 && !NILP (list)) wrong_type_argument (Qlistp, list);
            return ret;"
           "Lisp_Object tail = list; --m;
            while (m > 0 && CONSP (tail)) { tail = XCDR (tail); m--; }
            if (CONSP (tail)) XSETCDR (tail, Qnil);
            else if (!NILP (tail)) wrong_type_argument (Qlistp, list);
            return list;")))
    (require (= (join p " ") (join (cc-tokens (cat3 prefix " " body)) " "))
             (if copying "DEFUN: unsupported take traversal" "DEFUN: unsupported ntake traversal"))
    (at (read-all (if copying "(lp_dp_prefix n list 1)" "(lp_dp_prefix n list 0)")) 0)))

(defun dp-slice-name ((name str)) bool
  (or (= name "Fsubstring") (= name "Fsubstring_no_properties")))

(defun dp-slice-body ((name str) (p node)) node
  (let* ((props (= name "Fsubstring"))
         (pattern (if props
           "Lisp_Object res; ptrdiff_t size, ifrom, ito;
            size = CHECK_VECTOR_OR_STRING (string);
            validate_subarray (string, from, to, size, &ifrom, &ito);
            if (STRINGP (string)) {
              ptrdiff_t from_byte = !ifrom ? 0 : string_char_to_byte (string, ifrom);
              ptrdiff_t to_byte = ito == size ? SBYTES (string) : string_char_to_byte (string, ito);
              res = make_specified_string (SSDATA (string) + from_byte,
                  ito - ifrom, to_byte - from_byte, STRING_MULTIBYTE (string));
              copy_text_properties (make_fixnum (ifrom), make_fixnum (ito),
                  string, make_fixnum (0), res, Qnil);
            } else res = Fvector (ito - ifrom, aref_addr (string, ifrom));
            return res;"
           "ptrdiff_t from_char, to_char, from_byte, to_byte, size;
            CHECK_STRING (string); size = SCHARS (string);
            validate_subarray (string, from, to, size, &from_char, &to_char);
            from_byte = !from_char ? 0 : string_char_to_byte (string, from_char);
            to_byte = to_char == size ? SBYTES (string) : string_char_to_byte (string, to_char);
            return make_specified_string (SSDATA (string) + from_byte,
              to_char - from_char, to_byte - from_byte, STRING_MULTIBYTE (string));")))
    (require (= (join p " ") (join (cc-tokens pattern) " "))
             (if props "DEFUN: unsupported substring traversal"
                       "DEFUN: unsupported substring-no-properties traversal"))
    (at (read-all (if props "(lp_dp_slice string from to 1)" "(lp_dp_slice string from to 0)")) 0)))

; Accept only the pinned traversal idioms. In particular, changing a
; comparator, the returned cell or the quit policy requires a new rule.
(defun dp-list-body ((fn str) (p node) (env node)) node
  (cond
    ((dp-slice-name fn) (dp-slice-body fn p))
    ((or (= fn "Fupcase") (= fn "Fdowncase") (= fn "Fcapitalize") (= fn "Fupcase_initials"))
     (let* ((mode (cond ((= fn "Fupcase") 0) ((= fn "Fdowncase") 1)
                        ((= fn "Fcapitalize") 2) (else 3)))
            (action (get (cc-tokens "CASE_UP CASE_DOWN CASE_CAPITALIZE CASE_CAPITALIZE_UP") mode)))
       (require (= (join p " ") (join (cc-tokens (cat3 "return casify_object (" action ", obj);")) " "))
                "DEFUN: unsupported casing action")
       (at (read-all (cat3 "(lp_dp_casify obj " (decimal mode) ")")) 0)))
    ((= fn "Fmake_char_table")
     (require (= (join p " ") (join (cc-tokens "
         Lisp_Object vector;
         Lisp_Object n;
         int n_extras;
         int size;
         CHECK_SYMBOL (purpose);
         n = Fget (purpose, Qchar_table_extra_slots);
         if (NILP (n))
           n_extras = 0;
         else
           {
             CHECK_FIXNAT (n);
             n_extras = XFIXNUM (n);
           }
         size = CHAR_TABLE_STANDARD_SLOTS + n_extras;
         vector = make_vector (size, init);
         XSETPVECTYPE (XVECTOR (vector), PVEC_CHAR_TABLE);
         set_char_table_parent (vector, Qnil);
         set_char_table_purpose (vector, purpose);
         XSETCHAR_TABLE (vector, XCHAR_TABLE (vector));
         return vector;") " "))
              "DEFUN: unsupported make-char-table traversal")
     (at (read-all "(lp_dp_ct_new purpose init)") 0))
    ((= fn "Fchar_table_subtype")
     (require (= (join p " ") (join (cc-tokens "
         CHECK_CHAR_TABLE (char_table);
         return XCHAR_TABLE (char_table)->purpose;") " "))
              "DEFUN: unsupported char-table-subtype traversal")
     (at (read-all "(lp_dp_ct_type char_table)") 0))
    ((= fn "Fchar_table_parent")
     (require (= (join p " ") (join (cc-tokens "
         CHECK_CHAR_TABLE (char_table);
         return XCHAR_TABLE (char_table)->parent;") " "))
              "DEFUN: unsupported char-table-parent traversal")
     (at (read-all "(lp_dp_ct_parent char_table)") 0))
    ((= fn "Fset_char_table_parent")
     (require (= (join p " ") (join (cc-tokens "
         Lisp_Object temp;
         CHECK_CHAR_TABLE (char_table);
         if (!NILP (parent))
           {
             CHECK_CHAR_TABLE (parent);
             for (temp = parent; !NILP (temp); temp = XCHAR_TABLE (temp)->parent)
               if (EQ (temp, char_table))
                 error (\"Attempt to make a chartable be its own parent\");
           }
         set_char_table_parent (char_table, parent);
         return parent;") " "))
              "DEFUN: unsupported set-char-table-parent traversal")
     (at (read-all "(lp_dp_ct_parent_set char_table parent)") 0))
    ((= fn "Fchar_table_extra_slot")
     (require (= (join p " ") (join (cc-tokens "
         CHECK_CHAR_TABLE (char_table);
         CHECK_FIXNUM (n);
         if (XFIXNUM (n) < 0
             || XFIXNUM (n) >= CHAR_TABLE_EXTRA_SLOTS (XCHAR_TABLE (char_table)))
           args_out_of_range (char_table, n);
         return XCHAR_TABLE (char_table)->extras[XFIXNUM (n)];") " "))
              "DEFUN: unsupported char-table-extra-slot traversal")
     (at (read-all "(lp_dp_ct_extra char_table n)") 0))
    ((= fn "Fcharsetp")
     (require (= (join p " ") (join (cc-tokens "return (CHARSETP (object) ? Qt : Qnil);") " "))
              "DEFUN: unsupported charsetp traversal")
     (at (read-all "(if (< (dp_cs_lookup object) 0) (dp_nil) (dp_true))") 0))
    ((= fn "Fmap_charset_chars")
     (require (= (join p " ") (join (cc-tokens "
       struct charset *cs; unsigned from, to;
       CHECK_CHARSET_GET_CHARSET (charset, cs);
       if (NILP (from_code)) from = CHARSET_MIN_CODE (cs);
       else {
         CHECK_FIXNAT (from_code); from = XFIXNUM (from_code);
         if (from < CHARSET_MIN_CODE (cs)) from = CHARSET_MIN_CODE (cs);
       }
       if (NILP (to_code)) to = CHARSET_MAX_CODE (cs);
       else {
         CHECK_FIXNAT (to_code); to = XFIXNUM (to_code);
         if (to > CHARSET_MAX_CODE (cs)) to = CHARSET_MAX_CODE (cs);
       }
       map_charset_chars (NULL, function, arg, cs, from, to);
       return Qnil;") " ")) "DEFUN: unsupported map-charset-chars traversal")
     (at (read-all "(lp_dp_cs_map function charset arg from_code to_code)") 0))
    ((= fn "Funicode_property_table_internal")
     (require (= (join p " ") (join (cc-tokens "
        Lisp_Object table = uniprop_table (prop);
        if (CHAR_TABLE_P (table))
          return table;
        return Fcdr (Fassq (prop, Vchar_code_property_alist));") " ")) "DEFUN: unsupported unicode-property-table-internal traversal")
     (at (read-all "(lp_dp_uc_table prop)") 0))
    ((= fn "Fget_unicode_property_internal")
     (require (= (join p " ") (join (cc-tokens "
        CHECK_CHAR_TABLE (char_table);
        CHECK_CHARACTER (ch);
        if (! UNIPROP_TABLE_P (char_table))
          error (\"Invalid Unicode property table\");
        return get_unicode_property (char_table, XFIXNUM (ch));") " ")) "DEFUN: unsupported get-unicode-property-internal traversal")
     (at (read-all "(lp_dp_uc_access char_table ch (dp_nil) 0)") 0))
    ((= fn "Fput_unicode_property_internal")
     (require (= (join p " ") (join (cc-tokens "
        uniprop_encoder_t encoder;
        CHECK_CHAR_TABLE (char_table);
        CHECK_CHARACTER (ch);
        if (! UNIPROP_TABLE_P (char_table))
          error (\"Invalid Unicode property table\");
        encoder = uniprop_get_encoder (char_table);
        if (encoder)
          value = encoder (char_table, value);
        CHAR_TABLE_SET (char_table, XFIXNUM (ch), value);
        return Qnil;") " ")) "DEFUN: unsupported put-unicode-property-internal traversal")
     (at (read-all "(lp_dp_uc_access char_table ch value 1)") 0))
    ((= fn "Fmake_list")
     (dp-field-match p "
        Lisp_Object val = Qnil;
        CHECK_FIXNAT (length);
        for (EMACS_INT size = XFIXNAT (length); 0 < size; size--)
          {
            val = Fcons (init, val);
            rarely_quit (size);
          }
        return val;" "(lp_dp_make_list length init)"))
    ((= fn "Fcons")
     (dp-field-match p "
        register Lisp_Object val;
        if (cons_free_list)
          {
            ASAN_UNPOISON_CONS (cons_free_list);
            XSETCONS (val, cons_free_list);
            cons_free_list = cons_free_list->u.s.u.chain;
          }
        else
          {
            if (cons_block_index == CONS_BLOCK_SIZE)
              {
                struct cons_block *new
                  = lisp_align_malloc (sizeof *new, MEM_TYPE_CONS);
                memset (new->gcmarkbits, 0, sizeof new->gcmarkbits);
                ASAN_POISON_CONS_BLOCK (new);
                new->next = cons_block;
                cons_block = new;
                cons_block_index = 0;
              }
            ASAN_UNPOISON_CONS (&cons_block->conses[cons_block_index]);
            XSETCONS (val, &cons_block->conses[cons_block_index]);
            cons_block_index++;
          }
        XSETCAR (val, car);
        XSETCDR (val, cdr);
        eassert (!XCONS_MARKED_P (XCONS (val)));
        consing_until_gc -= sizeof (struct Lisp_Cons);
        cons_cells_consed++;
        return val;" "(dp_cons_run car cdr 1)"))
    ((= fn "Fmake_bool_vector")
     (dp-field-match p "
        CHECK_FIXNAT (length);
        EMACS_INT len = XFIXNAT (length);
        if (BOOL_VECTOR_LENGTH_MAX < len)
          memory_full (SIZE_MAX);
        Lisp_Object val = make_clear_bool_vector (len, NILP (init));
        return NILP (init) ? val : bool_vector_fill (val, init);" "(lp_dp_bits_make length init)"))
    ((= fn "Fmake_record")
     (dp-field-match p "CHECK_FIXNAT (slots); EMACS_INT size = XFIXNAT (slots) + 1;
       struct Lisp_Vector *p = allocate_record (size); p->contents[0] = type;
       for (ptrdiff_t i = 1; i < size; i++) p->contents[i] = init;
       return make_lisp_ptr (p, Lisp_Vectorlike);" "(lp_dp_rec_make type slots init)"))
    ((= fn "Fmake_vector")
     (dp-field-match p "CHECK_TYPE (FIXNATP (length) && XFIXNAT (length) <= PTRDIFF_MAX,
       Qwholenump, length); return make_vector (XFIXNAT (length), init);"
       "(lp_dp_vec_public length init)"))
    ((= fn "Foptimize_char_table")
     (require (= (join p " ") (join (cc-tokens "
        Lisp_Object elt;
        int i;
        CHECK_CHAR_TABLE (char_table);
        for (i = 0; i < chartab_size[0]; i++)
          {
            elt = XCHAR_TABLE (char_table)->contents[i];
            if (SUB_CHAR_TABLE_P (elt))
              set_char_table_contents
                (char_table, i, optimize_sub_char_table (elt, test));
          }
        set_char_table_ascii (char_table, char_table_ascii (char_table));
        return Qnil;") " ")) "DEFUN: unsupported optimize-char-table traversal")
     (at (read-all "(lp_dp_ct_optimize char_table test (dp_ct_eq_symbol))") 0))
    ((= fn "Fmap_char_table")
     (require (= (join p " ") (join (cc-tokens "
       CHECK_CHAR_TABLE (char_table);
       map_char_table (NULL, function, char_table, char_table);
       return Qnil;") " ")) "DEFUN: unsupported map-char-table traversal")
     (at (read-all "(if (= (lp_dp_char_table_p char_table) 0) (dp_bad_index 6 char_table)
                       (dp_ct_each function char_table))") 0))
    ((= fn "Fchar_table_range")
     (require (= (join p " ") (join (cc-tokens "
        Lisp_Object val;
        CHECK_CHAR_TABLE (char_table);
        if (NILP (range))
          val = XCHAR_TABLE (char_table)->defalt;
        else if (CHARACTERP (range))
          val = CHAR_TABLE_REF (char_table, XFIXNAT (range));
        else if (CONSP (range))
          {
            int from, to;
            CHECK_CHARACTER_CAR (range);
            CHECK_CHARACTER_CDR (range);
            from = XFIXNAT (XCAR (range));
            to = XFIXNAT (XCDR (range));
            val = char_table_ref_and_range (char_table, from, &from, &to);
          }
        else
          error (RANGE_ERROR);
        return val;") " ")) "DEFUN: unsupported char-table-range traversal")
     (at (read-all "(lp_dp_ct_query char_table range)") 0))
    ((= fn "Fset_char_table_range")
     (require (= (join p " ") (join (cc-tokens "
       CHECK_CHAR_TABLE (char_table);
       if (EQ (range, Qt)) {
         int i; set_char_table_ascii (char_table, value);
         for (i = 0; i < chartab_size[0]; i++) set_char_table_contents (char_table, i, value);
       } else if (NILP (range)) set_char_table_defalt (char_table, value);
       else if (CHARACTERP (range)) char_table_set (char_table, XFIXNUM (range), value);
       else if (CONSP (range)) {
         CHECK_CHARACTER_CAR (range); CHECK_CHARACTER_CDR (range);
         char_table_set_range (char_table, XFIXNUM (XCAR (range)), XFIXNUM (XCDR (range)), value);
       } else error (RANGE_ERROR);
       return value;") " ")) "DEFUN: unsupported set-char-table-range traversal")
     (at (read-all "(lp_dp_ct_assign char_table range value)") 0))
    ((= fn "Fset_char_table_extra_slot")
     (require (= (join p " ") (join (cc-tokens "
         CHECK_CHAR_TABLE (char_table);
         CHECK_FIXNUM (n);
         if (XFIXNUM (n) < 0
             || XFIXNUM (n) >= CHAR_TABLE_EXTRA_SLOTS (XCHAR_TABLE (char_table)))
           args_out_of_range (char_table, n);
         set_char_table_extras (char_table, XFIXNUM (n), value);
         return value;") " "))
              "DEFUN: unsupported set-char-table-extra-slot traversal")
     (at (read-all "(lp_dp_ct_link char_table n value)") 0))
    ((= fn "Fcase_table_p")
     (require (= (join p " ") (join (cc-tokens "
      Lisp_Object up, canon, eqv;
      if (! CHAR_TABLE_P (object))
      return Qnil;
      if (! EQ (XCHAR_TABLE (object)->purpose, Qcase_table))
      return Qnil;
      up = XCHAR_TABLE (object)->extras[0];
      canon = XCHAR_TABLE (object)->extras[1];
      eqv = XCHAR_TABLE (object)->extras[2];
      return ((NILP (up) || CHAR_TABLE_P (up))
      && ((NILP (canon) && NILP (eqv))
      || (CHAR_TABLE_P (canon)
      && (NILP (eqv) || CHAR_TABLE_P (eqv))))
      ? Qt : Qnil);") " "))
              "DEFUN: unsupported case-table-p traversal")
     (at (read-all "(lp_dp_ct_predicate object)") 0))
    ((= fn "Fcurrent_case_table")
     (require (= (join p " ") (join (cc-tokens "
      return BVAR (current_buffer, downcase_table);") " "))
              "DEFUN: unsupported current-case-table traversal")
     (at (read-all "(dp_case_table 1)") 0))
    ((= fn "Fstandard_case_table")
     (require (= (join p " ") (join (cc-tokens "
      return Vascii_downcase_table;") " "))
              "DEFUN: unsupported standard-case-table traversal")
     (at (read-all "(dp_ct_standard)") 0))
    ((= fn "Fset_case_table")
     (require (= (join p " ") (join (cc-tokens "
      return set_case_table (table, 0);") " "))
              "DEFUN: unsupported set-case-table traversal")
     (at (read-all "(lp_dp_ct_set table 0)") 0))
    ((= fn "Fset_standard_case_table")
     (require (= (join p " ") (join (cc-tokens "
      return set_case_table (table, 1);") " "))
              "DEFUN: unsupported set-standard-case-table traversal")
     (at (read-all "(lp_dp_ct_set table 1)") 0))
    ((= fn "Fsymbol_name")
     (require (= (join p " ") (join (cc-tokens "register Lisp_Object name;
       CHECK_SYMBOL (symbol); name = SYMBOL_NAME (symbol); return name;") " "))
       "DEFUN: unsupported symbol-name traversal")
     (at (read-all "(lp_dp_symbol_name symbol)") 0))
    ((= fn "Funibyte_char_to_multibyte")
     (require (= (join p " ") (join (cc-tokens "
       int c; CHECK_CHARACTER (ch); c = XFIXNAT (ch);
       if (c >= 0x100) error (\"Not a unibyte character: %d\", c);
       return make_fixnum (make_char_multibyte (c));") " "))
       "DEFUN: unsupported unibyte-char-to-multibyte traversal")
     (at (read-all "(lp_dp_to_multi ch)") 0))
    ((= fn "Fmultibyte_char_to_unibyte")
     (require (= (join p " ") (join (cc-tokens "
       int cm; CHECK_CHARACTER (ch); cm = XFIXNAT (ch);
       if (cm < 256) return ch;
       else { int cu = CHAR_TO_BYTE_SAFE (cm); return make_fixnum (cu); }") " "))
       "DEFUN: unsupported multibyte-char-to-unibyte traversal")
     (at (read-all "(lp_dp_to_uni ch)") 0))
    ((= fn "Fcompare_strings")
     (require (= (join p " ") (join (cc-tokens "
       ptrdiff_t from1, to1, from2, to2, i1, i1_byte, i2, i2_byte;
       CHECK_STRING (str1); CHECK_STRING (str2);
       if (FIXNUMP (end1) && SCHARS (str1) < XFIXNUM (end1)) end1 = make_fixnum (SCHARS (str1));
       if (FIXNUMP (end2) && SCHARS (str2) < XFIXNUM (end2)) end2 = make_fixnum (SCHARS (str2));
       validate_subarray (str1, start1, end1, SCHARS (str1), &from1, &to1);
       validate_subarray (str2, start2, end2, SCHARS (str2), &from2, &to2);
       i1 = from1; i2 = from2;
       i1_byte = string_char_to_byte (str1, i1);
       i2_byte = string_char_to_byte (str2, i2);
       while (i1 < to1 && i2 < to2) {
         int c1 = fetch_string_char_as_multibyte_advance (str1, &i1, &i1_byte);
         int c2 = fetch_string_char_as_multibyte_advance (str2, &i2, &i2_byte);
         if (c1 == c2) continue;
         if (!NILP (ignore_case)) {
           c1 = XFIXNUM (Fupcase (make_fixnum (c1)));
           c2 = XFIXNUM (Fupcase (make_fixnum (c2)));
         }
         if (c1 == c2) continue;
         if (c1 < c2) return make_fixnum (- i1 + from1);
         else return make_fixnum (i1 - from1);
       }
       if (i1 < to1) return make_fixnum (i1 - from1 + 1);
       if (i2 < to2) return make_fixnum (- i1 + from1 - 1);
       return Qt;") " ")) "DEFUN: unsupported compare-strings traversal")
     (at (read-all "(lp_dp_compare_strings str1 start1 end1 str2 start2 end2 ignore_case)") 0))
    ((= fn "Fstring_lessp")
     (require (= (join p " ") (join (cc-tokens "
       if (SYMBOLP (string1)) string1 = SYMBOL_NAME (string1); else CHECK_STRING (string1);
       if (SYMBOLP (string2)) string2 = SYMBOL_NAME (string2); else CHECK_STRING (string2);
       return string_cmp (string1, string2) < 0 ? Qt : Qnil;") " "))
       "DEFUN: unsupported string-lessp traversal")
     (at (read-all "(lp_dp_string_lessp string1 string2)") 0))
    ((= fn "Fstring_equal")
     (require (= (join p " ") (join (cc-tokens "
       if (SYMBOLP (s1)) s1 = SYMBOL_NAME (s1);
       if (SYMBOLP (s2)) s2 = SYMBOL_NAME (s2);
       CHECK_STRING (s1); CHECK_STRING (s2);
       if (SCHARS (s1) != SCHARS (s2) || SBYTES (s1) != SBYTES (s2)
           || memcmp (SDATA (s1), SDATA (s2), SBYTES (s1))) return Qnil;
       return Qt;") " ")) "DEFUN: unsupported string-equal traversal")
     (at (read-all "(lp_dp_string_equal s1 s2)") 0))
    ((= fn "Fcopy_sequence")
     (let ((pattern (cc-tokens "if (NILP (arg)) return arg;
        if (CONSP (arg)) {
          Lisp_Object val = Fcons (XCAR (arg), Qnil);
          Lisp_Object prev = val;
          Lisp_Object tail = XCDR (arg);
          FOR_EACH_TAIL (tail) {
            Lisp_Object c = Fcons (XCAR (tail), Qnil);
            XSETCDR (prev, c); prev = c;
          }
          CHECK_LIST_END (tail, tail); return val;
        }
        if (STRINGP (arg)) {
          ptrdiff_t bytes = SBYTES (arg);
          ptrdiff_t chars = SCHARS (arg);
          Lisp_Object val = STRING_MULTIBYTE (arg)
            ? make_uninit_multibyte_string (chars, bytes) : make_uninit_string (bytes);
          memcpy (SDATA (val), SDATA (arg), bytes);
          INTERVAL ivs = string_intervals (arg);
          if (ivs) {
            INTERVAL copy = copy_intervals (ivs, 0, chars);
            set_interval_object (copy, val);
            set_string_intervals (val, copy);
          }
          return val;
        }
        if (VECTORP (arg)) return Fvector (ASIZE (arg), XVECTOR (arg)->contents);
        if (RECORDP (arg)) return Frecord (PVSIZE (arg), XVECTOR (arg)->contents);
        if (CHAR_TABLE_P (arg)) return copy_char_table (arg);
        if (BOOL_VECTOR_P (arg)) {
          EMACS_INT nbits = bool_vector_size (arg);
          ptrdiff_t nbytes = bool_vector_bytes (nbits);
          Lisp_Object val = make_uninit_bool_vector (nbits);
          memcpy (bool_vector_data (val), bool_vector_data (arg), nbytes);
          return val;
        }
        wrong_type_argument (Qsequencep, arg);")))
       (require (= (join p " ") (join pattern " ")) "DEFUN: unsupported copy-sequence traversal")
       (at (read-all "(lp_dp_copy_sequence arg)") 0)))
    ((= fn "Fcopy_alist")
     (require (= (join p " ") (join (cc-tokens "CHECK_LIST (alist);
        if (NILP (alist)) return alist;
        alist = Fcopy_sequence (alist);
        for (Lisp_Object tem = alist; !NILP (tem); tem = XCDR (tem)) {
          Lisp_Object car = XCAR (tem);
          if (CONSP (car)) XSETCAR (tem, Fcons (XCAR (car), XCDR (car)));
        }
        return alist;") " ")) "DEFUN: unsupported copy-alist traversal")
     (at (read-all "(lp_dp_copy_alist alist)") 0))
    ((= fn "Fdelq")
     (require (= (join p " ") (join (cc-tokens "Lisp_Object prev = Qnil, tail = list;
        FOR_EACH_TAIL (tail) {
          Lisp_Object tem = XCAR (tail);
          if (EQ (elt, tem)) {
            if (NILP (prev)) list = XCDR (tail);
            else Fsetcdr (prev, XCDR (tail));
          } else prev = tail;
        }
        CHECK_LIST_END (tail, list); return list;") " ")) "DEFUN: unsupported delq traversal")
     (at (read-all "(lp_dp_delq_loop elt list (dp_nil) list list 2 0)") 0))
    ((or (= fn "Ftake") (= fn "Fntake")) (dp-take-body fn p))
    ((= fn "Fnthcdr")
     (require (= (join p " ") (join (cc-tokens "Lisp_Object tail = list;
        CHECK_INTEGER (n);
        EMACS_INT large_num = EMACS_INT_MAX;
        EMACS_INT num;
        if (FIXNUMP (n))
        {
        num = XFIXNUM (n);
        if (num <= SMALL_LIST_LEN_MAX)
        {
        for (; 0 < num; num--, tail = XCDR (tail))
        if (! CONSP (tail))
        {
        CHECK_LIST_END (tail, list);
        return Qnil;
        }
        return tail;
        }
        }
        else
        {
        if (mpz_sgn (*xbignum_val (n)) < 0)
        return tail;
        num = large_num;
        }
        EMACS_INT tortoise_num = num;
        Lisp_Object saved_tail = tail;
        FOR_EACH_TAIL_SAFE (tail)
        {
        if (BASE_EQ (tail, li.tortoise))
        tortoise_num = num;
        saved_tail = XCDR (tail);
        num--;
        if (num == 0)
        return saved_tail;
        rarely_quit (num);
        }
        tail = saved_tail;
        if (! CONSP (tail))
        {
        CHECK_LIST_END (tail, list);
        return Qnil;
        }
        intptr_t cycle_length = tortoise_num - num;
        if (! FIXNUMP (n))
        {
        if (cycle_length <= ULONG_MAX)
        num += mpz_tdiv_ui (*xbignum_val (n), cycle_length);
        else
        {
        mpz_set_intmax (mpz[0], cycle_length);
        mpz_tdiv_r (mpz[0], *xbignum_val (n), mpz[0]);
        intptr_t iz;
        mpz_export (&iz, NULL, -1, sizeof iz, 0, 0, mpz[0]);
        num += iz;
        }
        num += cycle_length - large_num % cycle_length;
        }
        num %= cycle_length;
        for (; 0 < num; num--)
        {
        tail = XCDR (tail);
        rarely_quit (num);
        }
        return tail;") " "))
              "DEFUN: unsupported nthcdr traversal")
     (at (read-all "(lp_dp_nthcdr n list)") 0))
    ((= fn "Fnth")
     (require (= (join p " ") (join (cc-tokens "return Fcar (Fnthcdr (n, list));") " "))
              "DEFUN: unsupported nth traversal")
     (at (read-all "(lp_dp_car (lp_dp_nthcdr n list))") 0))
    ((= fn "Felt")
     (require (= (join p " ") (join (cc-tokens "if (CONSP (sequence) || NILP (sequence))
        return Fcar (Fnthcdr (n, sequence));
        CHECK_ARRAY (sequence, Qsequencep);
        return Faref (sequence, n);") " "))
              "DEFUN: unsupported elt traversal")
     (at (read-all "(lp_dp_elt sequence n)") 0))
    ((= fn "Faref")
     (require (= (join p " ") (join (cc-tokens "register EMACS_INT idxval;
        CHECK_FIXNUM (idx);
        idxval = XFIXNUM (idx);
        if (STRINGP (array))
        {
        int c;
        ptrdiff_t idxval_byte;
        if (idxval < 0 || idxval >= SCHARS (array))
        args_out_of_range (array, idx);
        if (! STRING_MULTIBYTE (array))
        return make_fixnum ((unsigned char) SREF (array, idxval));
        idxval_byte = string_char_to_byte (array, idxval);
        c = STRING_CHAR (SDATA (array) + idxval_byte);
        return make_fixnum (c);
        }
        else if (BOOL_VECTOR_P (array))
        {
        if (idxval < 0 || idxval >= bool_vector_size (array))
        args_out_of_range (array, idx);
        return bool_vector_ref (array, idxval);
        }
        else if (CHAR_TABLE_P (array))
        {
        CHECK_CHARACTER (idx);
        return CHAR_TABLE_REF (array, idxval);
        }
        else
        {
        ptrdiff_t size = 0;
        if (VECTORP (array))
        size = ASIZE (array);
        else if (CLOSUREP (array) || RECORDP (array))
        size = PVSIZE (array);
        else
        wrong_type_argument (Qarrayp, array);
        if (idxval < 0 || idxval >= size)
        args_out_of_range (array, idx);
        return AREF (array, idxval);
        }") " "))
              "DEFUN: unsupported aref traversal")
     (at (read-all "(lp_dp_index array idx)") 0))
    (else (dp-scan-body fn p env))))

(defun dp-scan-body ((fn str) (p node) (env node)) node
  (let* ((mode (cond ((= fn "Fsafe_length") 0) ((= fn "Fproper_list_p") 1)
                     ((= fn "Fmemq") 2) ((= fn "Fassq") 3) ((= fn "Frassq") 4) (else -1))))
    (if (< mode 0)
      (if (or (= fn "Flength") (= fn "Flength_less") (= fn "Flength_greater")
              (= fn "Flength_equal") (= fn "Fstring_bytes"))
        (dp-length-body fn p) (dp-body p env))
      (let* ((pattern
               (cond ((= mode 0) "ptrdiff_t len = 0; FOR_EACH_TAIL_SAFE (list) len++; return make_fixnum (len);")
                     ((= mode 1) "ptrdiff_t len = 0; Lisp_Object last_tail = object; Lisp_Object tail = object;
                       FOR_EACH_TAIL_SAFE (tail) { len++; rarely_quit (len); last_tail = XCDR (tail); }
                       if (!NILP (last_tail)) return Qnil; return make_fixnum (len);")
                     ((= mode 2) "Lisp_Object tail = list; FOR_EACH_TAIL (tail)
                       if (EQ (XCAR (tail), elt)) return tail; CHECK_LIST_END (tail, list); return Qnil;")
                     (else (cat3 "Lisp_Object tail = alist; FOR_EACH_TAIL (tail)
                       if (CONSP (XCAR (tail)) && EQ (" (if (= mode 3) "XCAR" "XCDR")
                       " (XCAR (tail)), key)) return XCAR (tail); CHECK_LIST_END (tail, alist); return Qnil;"))))
             (list0 (cond ((= mode 1) "object") ((>= mode 3) "alist") (else "list")))
             (key (cond ((< mode 2) "(dp_nil)") ((= mode 2) "elt") (else "key"))))
        (require (= (join p " ") (join (cc-tokens pattern) " ")) "DEFUN: unsupported list traversal")
        (at (read-all (cat4 "(lp_dp_walk " (decimal mode) " "
                       (cat4 key " " (cat4 list0 " " list0 " ") (cat list0 " 2 0)")))) 0)))))

; The argument array belongs to the caller. Only its length crosses into
; the item language. The native entry copies the array before returning.
(defun dp-many-entry ((s str) (name str) (start i64) (out node)) node
  (let* ((record (= name "record"))
         (prefix (cat3 "\nDEFUN (\"" name "\","))
         (a (+ (cc-find s prefix start) (bytes prefix)))
         (brace (+ 1 (cc-find s "\n{" a)))
         (end (+ 2 (cc-find s "\n}" brace)))
         (expected (if (= name "list")
           "Flist, Slist, 0, MANY, 0, doc: ) (ptrdiff_t nargs, Lisp_Object *args)
            { register Lisp_Object val; val = Qnil;
              while (nargs > 0) { nargs--; val = Fcons (args[nargs], val); } return val; }"
           (if (= name "bool-vector")
           "Fbool_vector, Sbool_vector, 0, MANY, 0, doc: ) (ptrdiff_t nargs, Lisp_Object *args)
            { if (BOOL_VECTOR_LENGTH_MAX < nargs) memory_full (SIZE_MAX);
              Lisp_Object vector = make_clear_bool_vector (nargs, true);
              for (ptrdiff_t i = 0; i < nargs; i++) if (!NILP (args[i])) bool_vector_set (vector, i, true);
              return vector; }"
           (if record
           "Frecord, Srecord, 1, MANY, 0, doc: ) (ptrdiff_t nargs, Lisp_Object *args)
            { struct Lisp_Vector *p = allocate_record (nargs);
              memcpy (p->contents, args, nargs * sizeof *args);
              return make_lisp_ptr (p, Lisp_Vectorlike); }"
           "Fvector, Svector, 0, MANY, 0, doc: ) (ptrdiff_t nargs, Lisp_Object *args)
            { Lisp_Object val = make_uninit_vector (nargs);
              struct Lisp_Vector *p = XVECTOR (val);
              memcpy (p->contents, args, nargs * sizeof *args);
              return val; }")))))
    (require (= (join (cc-tokens (slice s a end)) " ") (join (cc-tokens expected) " "))
             "DEFUN: unsupported vector argument array")
    (put out (cat4 "(defun lp_dp_export_f" (if (= name "bool-vector") "bool_vector" name) " ((nargs i64)) i64 (lp_dp_vec_count nargs "
                   (if record "1))" "0))")))
    (one (decimal end) (iv-num brace))))

(defun dp-entry ((s str) (name str) (start i64) (out node) (fields node) (macros node)) node
  (let* ((rule (lookup fields name)) (prefix (cat3 "\nDEFUN (\"" name "\",")) (a (+ (cc-find s prefix start) (bytes prefix)))
         (brace (+ 1 (cc-find s "\n{" a))) (end (+ 2 (cc-find s "\n}" brace)))
         (header (cc-tokens (slice s a (cc-find s "doc:" a))))
         (fn (cc-ident (cc-take header))) (pos0 (iv-num (- brace 2)))
         (env (copy macros)) (args (node "(")))
    (require (and (begins fn "F") (= fn (cat "F" (lower (slice fn 1 (bytes fn))))))
             "DEFUN: unexpected external spelling")
    (cc-expect header ",") (cc-take header) (cc-expect header ",")
    (let ((minimum (cc-number (cc-take header))))
      (cc-expect header ",")
      (let ((maximum (cc-number (cc-take header))))
        ; A fixed list of Lisp_Object parameters may span several lines.
        (while (and (> (pos pos0) a) (/= (byte-at s (pos pos0)) 40))
          (move pos0 (- (pos pos0) 1)))
        (let ((ps (cc-tokens (slice s (pos pos0) brace))))
          (cc-expect ps "(")
          (when (= maximum 0) (cc-expect ps "void"))
          (while (not (cc-eat ps ")"))
            (when (> (size args) 0) (cc-expect ps ","))
            (cc-eat ps "register") (cc-expect ps "Lisp_Object")
            (let ((arg0 (cc-ident (cc-take ps))))
              (push! env (one arg0 (node (lower arg0))))
              (push! args (iv-binding (lower arg0) (node "item")))))
          (require (and (= (cc-look ps) "") (<= minimum maximum) (= maximum (size args))
                        (cond ((found rule)
                               (let ((r (at rule 0)))
                                 (and (= (lower fn) (get r 1)) (= minimum (pos (at r 2)))
                                      (= maximum (pos (at r 3))) (= (iv-text args) (dp-field-signature r)))))
                              ((or (= fn "Fstandard_case_table") (= fn "Fcurrent_case_table"))
                               (and (= minimum 0) (= maximum 0)))
                              ((or (= fn "Fset_char_table_extra_slot") (= fn "Fset_char_table_range")) (and (= minimum 3) (= maximum 3)))
                              ((= fn "Fmake_record") (and (= minimum 3) (= maximum 3)))
                              ((or (= fn "Fcons") (= fn "Fmake_list")) (and (= minimum 2) (= maximum 2)))
                              ((or (= fn "Fmake_vector") (= fn "Fmake_bool_vector")) (and (= minimum 2) (= maximum 2)))
                              ((dp-slice-name fn) (and (= minimum 1) (= maximum 3)))
                              ((= fn "Funicode_property_table_internal") (and (= minimum 1) (= maximum 1)))
                              ((= fn "Fget_unicode_property_internal") (and (= minimum 2) (= maximum 2)))
                              ((= fn "Fput_unicode_property_internal") (and (= minimum 3) (= maximum 3)))
                              ((= fn "Foptimize_char_table") (and (= minimum 1) (= maximum 2)))
                              ((= fn "Fchar_table_range") (and (= minimum 2) (= maximum 2)))
                              ((= fn "Fmap_charset_chars") (and (= minimum 2) (= maximum 5)))
                              ((= fn "Fcompare_strings") (and (= minimum 6) (= maximum 7)))
                              (else (and (>= minimum 1) (<= maximum 2))))) "DEFUN: ABI mismatch"))))
    (let* ((source (slice s (+ brace 1) (- end 1)))
           ; Match the apostrophe in the pinned diagnostic before C tokenization.
           (code (if (= fn "Fset_char_table_range")
                   (cc-replace source "\"Invalid RANGE argument to `set-char-table-range'\"" "RANGE_ERROR")
                   (if (= fn "Fchar_table_range")
                     (cc-replace source "\"Invalid RANGE argument to `char-table-range'\"" "RANGE_ERROR") source)))
           (body (if (found rule) (dp-window-body fn (cc-tokens code) (at rule 0))
                   (dp-list-body fn (cc-tokens code) env)))
           (d (two "(" (node "defun") (node (cat "lp_dp_export_" (lower fn))))))
      (push! d args) (put d "item") (push! d body) (put out (iv-text d)))
    (one (decimal end) (iv-num brace))))

(defun dp-subarray-helper ((s str) (out node)) str
  (let* ((a (cc-find s "\nvoid\nvalidate_subarray (" 0))
         (b (+ 2 (cc-find s "\n}" a))))
    (require (= (join (cc-tokens (slice s a b)) " ")
                (join (cc-tokens "void validate_subarray (Lisp_Object array, Lisp_Object from, Lisp_Object to,
                  ptrdiff_t size, ptrdiff_t *ifrom, ptrdiff_t *ito) {
                  EMACS_INT f, t;
                  if (FIXNUMP (from)) { f = XFIXNUM (from); if (f < 0) f += size; }
                  else if (NILP (from)) f = 0; else wrong_type_argument (Qintegerp, from);
                  if (FIXNUMP (to)) { t = XFIXNUM (to); if (t < 0) t += size; }
                  else if (NILP (to)) t = size; else wrong_type_argument (Qintegerp, to);
                  if (!(0 <= f && f <= t && t <= size)) args_out_of_range_3 (array, from, to);
                  *ifrom = f; *ito = t; }") " "))
             "DEFUN: unsupported validate_subarray")
    (put out "(defun lp_dp_subarray_start ((from item) (size i64)) i64 (lp_dp_endpoint from size 0))")
    (cat (slice s 0 a) (slice s b (bytes s)))))

(defun dp-both-helper ((s str) (out node)) str
  (let* ((a (cc-find s "\nLisp_Object\nsubstring_both (" 0))
         (b (+ 2 (cc-find s "\n}" a))))
    (require (= (join (cc-tokens (slice s a b)) " ")
                (join (cc-tokens "Lisp_Object substring_both (Lisp_Object string, ptrdiff_t from,
                  ptrdiff_t from_byte, ptrdiff_t to, ptrdiff_t to_byte) {
                  Lisp_Object res; ptrdiff_t size = CHECK_VECTOR_OR_STRING (string);
                  if (!(0 <= from && from <= to && to <= size))
                    args_out_of_range_3 (string, make_fixnum (from), make_fixnum (to));
                  if (STRINGP (string)) {
                    res = make_specified_string (SSDATA (string) + from_byte,
                      to - from, to_byte - from_byte, STRING_MULTIBYTE (string));
                    copy_text_properties (make_fixnum (from), make_fixnum (to),
                      string, make_fixnum (0), res, Qnil);
                  } else res = Fvector (to - from, aref_addr (string, from));
                  return res; }") " "))
             "DEFUN: unsupported substring_both")
    (put out "(defun lp_dp_substring_both ((seq item) (lo i64) (start i64) (hi i64) (end i64)) item
  (lp_dp_slice_both seq lo start hi end))")
    (cat (slice s 0 a) (slice s b (bytes s)))))

(defun dp-order-helper ((s str) (out node)) str
  (let* ((a (cc-find s "\n/* Check whether the platform allows access to unaligned addresses" 0))
         (cmp (cc-find s "\nstatic int\nstring_cmp (" a))
         (b (+ 2 (cc-find s "\n}" cmp))))
    (require (= (join (cc-tokens (slice s a b)) " ")
                (join (cc-tokens "
      #if (defined __x86_64__|| defined __amd64__      \\
           || defined __i386__ || defined __i386       \\
           || defined __arm64__ || defined __aarch64__ \\
           || defined __powerpc__ || defined __powerpc \\
           || defined __ppc__ || defined __ppc  \\
           || defined __s390__ || defined __s390x__)   \\
        && defined __OPTIMIZE__
      #define HAVE_FAST_UNALIGNED_ACCESS 1
      #else
      #define HAVE_FAST_UNALIGNED_ACCESS 0
      #endif
      static inline size_t
      load_unaligned_size_t (const void *p)
      {
        size_t x;
        memcpy (&x, p, sizeof x);
        return x;
      }
      static int
      string_cmp (Lisp_Object string1, Lisp_Object string2)
      {
        ptrdiff_t n = min (SCHARS (string1), SCHARS (string2));
        if ((!STRING_MULTIBYTE (string1) || SCHARS (string1) == SBYTES (string1))
            && (!STRING_MULTIBYTE (string2) || SCHARS (string2) == SBYTES (string2)))
          {
            int d = memcmp (SSDATA (string1), SSDATA (string2), n);
            if (d)
              return d;
            return n < SCHARS (string2) ? -1 : n < SCHARS (string1);
          }
        else if (STRING_MULTIBYTE (string1) && STRING_MULTIBYTE (string2))
          {
            ptrdiff_t nb1 = SBYTES (string1);
            ptrdiff_t nb2 = SBYTES (string2);
            ptrdiff_t nb = min (nb1, nb2);
            ptrdiff_t b = 0;
            if (HAVE_FAST_UNALIGNED_ACCESS)
              {
                int ws = sizeof (size_t);
                const char *w1 = SSDATA (string1);
                const char *w2 = SSDATA (string2);
                while (b < nb - ws + 1 &&    load_unaligned_size_t (w1 + b)
                                          == load_unaligned_size_t (w2 + b))
                  b += ws;
              }
            while (b < nb && SREF (string1, b) == SREF (string2, b))
              b++;
            if (b >= nb)
              return b < nb2 ? -1 : b < nb1;
            while ((SREF (string1, b) & 0xc0) == 0x80)
              b--;
            ptrdiff_t i1 = 0, i2 = 0;
            ptrdiff_t i1_byte = b, i2_byte = b;
            int c1 = fetch_string_char_advance_no_check (string1, &i1, &i1_byte);
            int c2 = fetch_string_char_advance_no_check (string2, &i2, &i2_byte);
            return c1 < c2 ? -1 : c1 > c2;
          }
        else if (STRING_MULTIBYTE (string1))
          {
            ptrdiff_t i1 = 0, i1_byte = 0, i2 = 0;
            while (i1 < n)
              {
                int c1 = fetch_string_char_advance_no_check (string1, &i1, &i1_byte);
                int c2 = SREF (string2, i2++);
                if (c1 != c2)
                  return c1 < c2 ? -1 : 1;
              }
            return i1 < SCHARS (string2) ? -1 : i1 < SCHARS (string1);
          }
        else
          {
            ptrdiff_t i1 = 0, i2 = 0, i2_byte = 0;
            while (i1 < n)
              {
                int c1 = SREF (string1, i1++);
                int c2 = fetch_string_char_advance_no_check (string2, &i2, &i2_byte);
                if (c1 != c2)
                  return c1 < c2 ? -1 : 1;
              }
            return i1 < SCHARS (string2) ? -1 : i1 < SCHARS (string1);
          }
      }") " "))
             "DEFUN: unsupported string_cmp")
    (put out "(defun lp_dp_string_cmp ((x item) (y item)) i64 (lp_dp_string_order x y))")
    (cat3 (slice s 0 a) "\nextern int string_cmp (Lisp_Object, Lisp_Object);" (slice s b (bytes s)))))

(defun dp-case-helpers ((s str)) str
  (let* ((a (cc-find s "\nstatic Lisp_Object\ndo_casify_natnum (" 0))
         (b (+ 2 (cc-find s "\n}" a)))
         (d (cc-find s "\nstatic int\nascii_casify_character (" b))
         (e (+ 2 (cc-find s "\n}" (cc-find s "\nstatic Lisp_Object\ncasify_object (" d)))))
    (require (= (join (cc-tokens (slice s a b)) " ")
                (join (cc-tokens "
      static Lisp_Object
      do_casify_natnum (struct casing_context *ctx, Lisp_Object obj)
      {
        int flagbits = (CHAR_ALT | CHAR_SUPER | CHAR_HYPER
                        | CHAR_SHIFT | CHAR_CTL | CHAR_META);
        int ch = XFIXNAT (obj);
        if (! (0 <= ch && ch <= flagbits))
          return obj;
        int flags = ch & flagbits;
        ch = ch & ~flagbits;
        bool multibyte = (ch >= 256
                          || !NILP (BVAR (current_buffer,
                                          enable_multibyte_characters)));
        if (! multibyte)
          ch = make_char_multibyte (ch);
        int cased = case_single_character (ctx, ch);
        if (cased == ch)
          return obj;
        if (! multibyte)
          cased = make_char_unibyte (cased);
        return make_fixed_natnum (cased | flags);
      }") " "))
             "DEFUN: unsupported do_casify_natnum")
    (require (= (join (cc-tokens (slice s b d)) " ")
                (join (cc-tokens "
      static Lisp_Object
      do_casify_multibyte_string (struct casing_context *ctx, Lisp_Object obj)
      {
        static_assert (offsetof (struct casing_str_buf, data) == 0);
        ptrdiff_t size = SCHARS (obj), n;
        USE_SAFE_ALLOCA;
        if (ckd_mul (&n, size, MAX_MULTIBYTE_LENGTH)
            || ckd_add (&n, n, sizeof (struct casing_str_buf)))
          n = PTRDIFF_MAX;
        unsigned char *dst = SAFE_ALLOCA (n);
        unsigned char *dst_end = dst + n;
        unsigned char *o = dst;
        const unsigned char *src = SDATA (obj);
        for (n = 0; size; --size)
          {
            if (dst_end - o < sizeof (struct casing_str_buf))
              string_overflow ();
            int ch = string_char_advance (&src);
            case_character ((struct casing_str_buf *) o, ctx, ch,
                            size > 1 ? src : NULL);
            n += ((struct casing_str_buf *) o)->len_chars;
            o += ((struct casing_str_buf *) o)->len_bytes;
          }
        eassert (o <= dst_end);
        obj = make_multibyte_string ((char *) dst, n, o - dst);
        SAFE_FREE ();
        return obj;
      }") " "))
             "DEFUN: unsupported do_casify_multibyte_string")
    (require (= (join (cc-tokens (slice s d e)) " ")
                (join (cc-tokens "
      static int
      ascii_casify_character (bool downcase, int c)
      {
        Lisp_Object cased = CHAR_TABLE_REF (downcase?
                                            uniprop_table (Qlowercase) :
                                            uniprop_table (Quppercase),
                                            c);
        return FIXNATP (cased) ? XFIXNAT (cased) : c;
      }
      static Lisp_Object
      do_casify_unibyte_string (struct casing_context *ctx, Lisp_Object obj)
      {
        ptrdiff_t i, size = SCHARS (obj);
        int ch, cased;
        obj = Fcopy_sequence (obj);
        for (i = 0; i < size; i++)
          {
            ch = make_char_multibyte (SREF (obj, i));
            cased = case_single_character (ctx, ch);
            if (ch == cased)
              continue;
            if (ASCII_CHAR_P (ch) && !SINGLE_BYTE_CHAR_P (cased))
              cased = ascii_casify_character (ctx->downcase_last, ch);
            SSET (obj, i, make_char_unibyte (cased));
          }
        return obj;
      }
      static Lisp_Object
      casify_object (enum case_action flag, Lisp_Object obj)
      {
        struct casing_context ctx;
        prepare_casing_context (&ctx, flag, false);
        if (FIXNATP (obj))
          return do_casify_natnum (&ctx, obj);
        else if (!STRINGP (obj))
          wrong_type_argument (Qchar_or_string_p, obj);
        else if (!SCHARS (obj))
          return obj;
        else if (STRING_MULTIBYTE (obj))
          return do_casify_multibyte_string (&ctx, obj);
        else
          return do_casify_unibyte_string (&ctx, obj);
      }") " "))
             "DEFUN: unsupported casify_object")
    (cat3 (slice s 0 a) "
static_assert (CASE_UP == 0 && CASE_DOWN == 1 && CASE_CAPITALIZE == 2 && CASE_CAPITALIZE_UP == 3);
static_assert (CHAR_MODIFIER_MASK == 264241152 && INT_WIDTH == 32);
Lisp_Object dp_case_table (EMACS_INT);
EMACS_INT dp_case_multi (void);
EMACS_INT dp_case_word (EMACS_INT);

Lisp_Object
dp_case_table (EMACS_INT table)
{
  switch (table)
    {
    case 0: return BVAR (current_buffer, upcase_table);
    case 1: return BVAR (current_buffer, downcase_table);
    case 2: return uniprop_table (Quppercase);
    case 3: return uniprop_table (Qlowercase);
    case 4: return uniprop_table (Qtitlecase);
    case 5: return uniprop_table (Qspecial_uppercase);
    case 6: return uniprop_table (Qspecial_lowercase);
    case 7: return uniprop_table (Qspecial_titlecase);
    default: emacs_abort ();
    }
}
EMACS_INT
dp_case_multi (void)
{
  return !NILP (BVAR (current_buffer, enable_multibyte_characters));
}
EMACS_INT
dp_case_word (EMACS_INT ch)
{
  if ((unsigned long) ch > MAX_CHAR) emacs_abort ();
  return case_ch_is_word (SYNTAX ((int) ch));
}
" (slice s e (bytes s)))))

(defun dp-ct-helpers ((s str) (out node)) str
  (let* ((a (cc-find s "static void set_canon (" 0))
         (b (cc-find s "DEFUN (\"case-table-p\"," a))
         (c (cc-find s "static Lisp_Object\ncheck_case_table (" b))
         (d (cc-find s "DEFUN (\"current-case-table\"," c))
         (e (cc-find s "static Lisp_Object set_case_table (" d))
         (f (cc-find s "DEFUN (\"set-case-table\"," e))
         (g (cc-find s "static Lisp_Object\nset_case_table (" f))
         (h (cc-find s "void\nsyms_of_casetab (" g)))
    (require (= (join (cc-tokens (slice s a b)) " ")
                (join (cc-tokens "
      static void set_canon (Lisp_Object case_table, Lisp_Object range, Lisp_Object elt);
      static void set_identity (Lisp_Object table, Lisp_Object c, Lisp_Object elt);
      static void shuffle (Lisp_Object table, Lisp_Object c, Lisp_Object elt);") " "))
             "DEFUN: unsupported case table callback declarations")
    (require (= (join (cc-tokens (slice s c d)) " ")
                (join (cc-tokens "
      static Lisp_Object
      check_case_table (Lisp_Object obj)
      {
      CHECK_TYPE (!NILP (Fcase_table_p (obj)), Qcase_table_p, obj);
      return (obj);
      }") " "))
             "DEFUN: unsupported check_case_table")
    (require (= (join (cc-tokens (slice s e f)) " ")
                (join (cc-tokens "
      static Lisp_Object set_case_table (Lisp_Object, bool);") " "))
             "DEFUN: unsupported set_case_table declaration")
    (require (= (join (cc-tokens (slice s g h)) " ")
                (join (cc-tokens "
      static Lisp_Object
      set_case_table (Lisp_Object table, bool standard)
      {
        Lisp_Object up, canon, eqv;
        check_case_table (table);
        up = XCHAR_TABLE (table)->extras[0];
        canon = XCHAR_TABLE (table)->extras[1];
        eqv = XCHAR_TABLE (table)->extras[2];
        if (NILP (up))
          {
            up = Fmake_char_table (Qcase_table, Qnil);
            map_char_table (set_identity, Qnil, table, up);
            map_char_table (shuffle, Qnil, table, up);
            set_char_table_extras (table, 0, up);
          }
        if (NILP (canon))
          {
            canon = Fmake_char_table (Qcase_table, Qnil);
            set_char_table_extras (table, 1, canon);
            map_char_table (set_canon, Qnil, table, table);
          }
        if (NILP (eqv))
          {
            eqv = Fmake_char_table (Qcase_table, Qnil);
            map_char_table (set_identity, Qnil, canon, eqv);
            map_char_table (shuffle, Qnil, canon, eqv);
            set_char_table_extras (table, 2, eqv);
          }
        set_char_table_extras (canon, 2, eqv);
        if (standard)
          {
            Vascii_downcase_table = table;
            Vascii_upcase_table = up;
            Vascii_canon_table = canon;
            Vascii_eqv_table = eqv;
          }
        else
          {
            bset_downcase_table (current_buffer, table);
            bset_upcase_table (current_buffer, up);
            bset_case_canon_table (current_buffer, canon);
            bset_case_eqv_table (current_buffer, eqv);
          }
        return table;
      }
      static void
      set_canon (Lisp_Object case_table, Lisp_Object range, Lisp_Object elt)
      {
        Lisp_Object up = XCHAR_TABLE (case_table)->extras[0];
        Lisp_Object canon = XCHAR_TABLE (case_table)->extras[1];
        if (FIXNATP (elt))
          Fset_char_table_range (canon, range, Faref (case_table, Faref (up, elt)));
      }
      static void
      set_identity (Lisp_Object table, Lisp_Object c, Lisp_Object elt)
      {
        if (FIXNATP (elt))
          {
            int from, to;
            if (CONSP (c))
              {
                from = XFIXNUM (XCAR (c));
                to = XFIXNUM (XCDR (c));
              }
            else
              from = to = XFIXNUM (c);
            to++;
            for (; from < to; from++)
              CHAR_TABLE_SET (table, from, make_fixnum (from));
          }
      }
      static void
      shuffle (Lisp_Object table, Lisp_Object c, Lisp_Object elt)
      {
        if (FIXNATP (elt))
          {
            int from, to;
            if (CONSP (c))
              {
                from = XFIXNUM (XCAR (c));
                to = XFIXNUM (XCDR (c));
              }
            else
              from = to = XFIXNUM (c);
            to++;
            for (; from < to; from++)
              {
                Lisp_Object tem = Faref (table, elt);
                Faset (table, elt, make_fixnum (from));
                Faset (table, make_fixnum (from), tem);
              }
          }
      }
      void
      init_casetab_once (void)
      {
        register int i;
        Lisp_Object down, up, eqv;
        DEFSYM (Qcase_table, \"case-table\");
        Fput (Qcase_table, Qchar_table_extra_slots, make_fixnum (3));
        down = Fmake_char_table (Qcase_table, Qnil);
        Vascii_downcase_table = down;
        set_char_table_purpose (down, Qcase_table);
        for (i = 0; i < 128; i++)
          {
            int c = (i >= 'A' && i <= 'Z') ? i + ('a' - 'A') : i;
            CHAR_TABLE_SET (down, i, make_fixnum (c));
          }
        set_char_table_extras (down, 1, Fcopy_sequence (down));
        up = Fmake_char_table (Qcase_table, Qnil);
        set_char_table_extras (down, 0, up);
        for (i = 0; i < 128; i++)
          {
            int c = (i >= 'a' && i <= 'z') ? i + ('A' - 'a') : i;
            CHAR_TABLE_SET (up, i, make_fixnum (c));
          }
        eqv = Fmake_char_table (Qcase_table, Qnil);
         for (i = 0; i < 128; i++)
           {
            int c = ((i >= 'A' && i <= 'Z') ? i + ('a' - 'A')
                     : ((i >= 'a' && i <= 'z') ? i + ('A' - 'a')
                        : i));
            CHAR_TABLE_SET (eqv, i, make_fixnum (c));
          }
        set_char_table_extras (down, 2, eqv);
        set_case_table (down, 1);
      }") " "))
             "DEFUN: unsupported case table reconstruction")
    (put out "(defun lp_dp_init_casetab ((down item)) item (lp_dp_ct_ascii down))")
    (cat3 (cat4 (slice s 0 a) (slice s b c) (slice s d e) (slice s f g)) "
static_assert (CHAR_TABLE_STANDARD_SLOTS == 68);
extern void lp_init_casetab (Lisp_Object);
Lisp_Object dp_ct_purpose (void);
Lisp_Object dp_ct_standard (void);
Lisp_Object dp_ct_publish (Lisp_Object, Lisp_Object, Lisp_Object, Lisp_Object, EMACS_INT);
Lisp_Object dp_ct_purpose (void) { return Qcase_table; }
Lisp_Object dp_ct_standard (void) { return Vascii_downcase_table; }

Lisp_Object
dp_ct_publish (Lisp_Object down, Lisp_Object up, Lisp_Object canon,
               Lisp_Object eqv, EMACS_INT standard)
{
  if (!CHAR_TABLE_P (down) || !CHAR_TABLE_P (up)
      || !CHAR_TABLE_P (canon) || !CHAR_TABLE_P (eqv))
    emacs_abort ();
  if (standard)
    {
      Vascii_downcase_table = down;
      Vascii_upcase_table = up;
      Vascii_canon_table = canon;
      Vascii_eqv_table = eqv;
    }
  else
    {
      bset_downcase_table (current_buffer, down);
      bset_upcase_table (current_buffer, up);
      bset_case_canon_table (current_buffer, canon);
      bset_case_eqv_table (current_buffer, eqv);
    }
  return down;
}

void
init_casetab_once (void)
{
  DEFSYM (Qcase_table, \"case-table\");
  Fput (Qcase_table, Qchar_table_extra_slots, make_fixnum (3));
  Vascii_downcase_table = Fmake_char_table (Qcase_table, Qnil);
  lp_init_casetab (Vascii_downcase_table);
}

" (slice s h (bytes s)))))

(defun dp-chartab-helpers ((s str) (out node)) str
  (let* ((a (cc-find s "\nstatic Lisp_Object\nmake_sub_char_table (" 0))
         (b (cc-find s "\nstatic Lisp_Object\nchar_table_ascii (" a))
         (c (cc-find s "\nstatic Lisp_Object\nsub_char_table_ref (" b))
         (d (cc-find s "\nstatic inline Lisp_Object\nchar_table_ref_simple (" c))
         (e (cc-find s "\nstatic Lisp_Object\nuniprop_table_uncompress (" d))
         (f (+ 2 (cc-find s "\n}" e))))
    (require (= (join (cc-tokens (slice s a b)) " ") (join (cc-tokens "
      static Lisp_Object
      make_sub_char_table (int depth, int min_char, Lisp_Object defalt)
      {
        int i;
        Lisp_Object table = make_uninit_sub_char_table (depth, min_char);
        for (i = 0; i < chartab_size[depth]; i++)
          XSUB_CHAR_TABLE (table)->contents[i] = defalt;
        return table;
      }") " "))
             "DEFUN: unsupported subtable initialization")
    (require (= (join (cc-tokens (slice s c d)) " ") (join (cc-tokens "
      static Lisp_Object
      sub_char_table_ref (Lisp_Object table, int c, bool is_uniprop)
      {
        struct Lisp_Sub_Char_Table *tbl = XSUB_CHAR_TABLE (table);
        Lisp_Object val;
        int idx = CHARTAB_IDX (c, tbl->depth, tbl->min_char);
        val = tbl->contents[idx];
        if (is_uniprop && UNIPROP_COMPRESSED_FORM_P (val))
          val = uniprop_table_uncompress (table, idx);
        if (SUB_CHAR_TABLE_P (val))
          val = sub_char_table_ref (val, c, is_uniprop);
        return val;
      }
      Lisp_Object
      char_table_ref (Lisp_Object table, int c)
      {
        struct Lisp_Char_Table *tbl = XCHAR_TABLE (table);
        Lisp_Object val;
        if (ASCII_CHAR_P (c))
          {
            val = tbl->ascii;
            if (SUB_CHAR_TABLE_P (val))
              val = XSUB_CHAR_TABLE (val)->contents[c];
          }
        else
          {
            val = tbl->contents[CHARTAB_IDX (c, 0, 0)];
            if (SUB_CHAR_TABLE_P (val))
              val = sub_char_table_ref (val, c, UNIPROP_TABLE_P (table));
          }
        if (NILP (val))
          {
            val = tbl->defalt;
            if (NILP (val) && CHAR_TABLE_P (tbl->parent))
              val = char_table_ref (tbl->parent, c);
          }
        return val;
      }") " "))
             "DEFUN: unsupported char_table_ref")
    (require (= (join (cc-tokens (slice s e f)) " ") (join (cc-tokens "
      static Lisp_Object
      uniprop_table_uncompress (Lisp_Object table, int idx)
      {
        Lisp_Object val = XSUB_CHAR_TABLE (table)->contents[idx];
        int min_char = XSUB_CHAR_TABLE (table)->min_char + chartab_chars[2] * idx;
        Lisp_Object sub = make_sub_char_table (3, min_char, Qnil);
        const unsigned char *p, *pend;
        set_sub_char_table_contents (table, idx, sub);
        p = SDATA (val), pend = p + SBYTES (val);
        if (*p == 1)
          {
            p++;
            idx = string_char_advance (&p);
            while (p < pend && idx < chartab_chars[2])
              {
                int v = string_char_advance (&p);
                set_sub_char_table_contents
                  (sub, idx++, v > 0 ? make_fixnum (v) : Qnil);
              }
          }
        else if (*p == 2)
          {
            p++;
            for (idx = 0; p < pend; )
              {
                int v = string_char_advance (&p);
                int count = 1;
                if (p < pend)
                  {
                    int len;
                    count = string_char_and_length (p, &len);
                    if (count < 128)
                      count = 1;
                    else
                      {
                        count -= 128;
                        p += len;
                      }
                  }
                while (count-- > 0)
                  set_sub_char_table_contents (sub, idx++, make_fixnum (v));
              }
          }
      #if 0
        else if (*p == 0)
          {
          }
      #endif
        return sub;
      }") " "))
             "DEFUN: unsupported Unicode property expansion")
    (put out "(defun lp_dp_char_table_ref ((table item) (c i64)) item (lp_dp_ct_find table c table 0 1 (dp_nil)))")
    (cat4 (cc-replace (slice s 0 a) "static Lisp_Object uniprop_table_uncompress (Lisp_Object, int);" "")
          "\n"
          (slice s b c) (cat (slice s d e) (slice s f (bytes s))))))

(defun dp-chartab-header ((s str)) str
  (let* ((a (cc-find s "\nINLINE Lisp_Object\nCHAR_TABLE_REF_ASCII (" 0))
         (b (cc-find s "\n#include \"comp.h\"" a)))
    (require (= (join (cc-tokens (slice s a b)) " ") (join (cc-tokens "
      INLINE Lisp_Object
      CHAR_TABLE_REF_ASCII (Lisp_Object ct, ptrdiff_t idx)
      {
        for (struct Lisp_Char_Table *tbl = XCHAR_TABLE (ct); ;
             tbl = XCHAR_TABLE (tbl->parent))
          {
            Lisp_Object val = (SUB_CHAR_TABLE_P (tbl->ascii)
                               ? XSUB_CHAR_TABLE (tbl->ascii)->contents[idx]
                               : tbl->ascii);
            if (NILP (val))
              val = tbl->defalt;
            if (!NILP (val) || NILP (tbl->parent))
              return val;
          }
      }
      INLINE Lisp_Object
      CHAR_TABLE_REF (Lisp_Object ct, int idx)
      {
        return (ASCII_CHAR_P (idx)
                ? CHAR_TABLE_REF_ASCII (ct, idx)
                : char_table_ref (ct, idx));
      }
      INLINE void
      CHAR_TABLE_SET (Lisp_Object ct, int idx, Lisp_Object val)
      {
        if (ASCII_CHAR_P (idx) && SUB_CHAR_TABLE_P (XCHAR_TABLE (ct)->ascii))
          set_sub_char_table_contents (XCHAR_TABLE (ct)->ascii, idx, val);
        else
          char_table_set (ct, idx, val);
      }") " "))
             "DEFUN: unsupported inline character table access")
    (cat3 (slice s 0 a) "
INLINE Lisp_Object
CHAR_TABLE_REF_ASCII (Lisp_Object ct, ptrdiff_t idx)
{
  eassert (0 <= idx && idx < 128);
  return char_table_ref (ct, (int) idx);
}
INLINE Lisp_Object
CHAR_TABLE_REF (Lisp_Object ct, int idx)
{
  return char_table_ref (ct, idx);
}
INLINE void
CHAR_TABLE_SET (Lisp_Object ct, int idx, Lisp_Object val)
{
  char_table_set (ct, idx, val);
}
" (slice s b (bytes s)))))

(defun dp-chartab-stores ((s str) (out node)) str
  (let* ((a (cc-find s "\nstatic Lisp_Object\nchar_table_ascii (" 0))
         (b (cc-find s "\nstatic Lisp_Object\ncopy_sub_char_table (" a))
         (endcopy (cc-find s "\nstatic inline Lisp_Object\nchar_table_ref_simple (" b))
         (c (cc-find s "\nstatic void\nsub_char_table_set (" b))
         (d (cc-find s "\nDEFUN (\"char-table-subtype\"," c)))
    (require (= (join (cc-tokens (slice s a b)) " ") (join (cc-tokens "
      static Lisp_Object
      char_table_ascii (Lisp_Object table)
      {
        Lisp_Object sub, val;
        sub = XCHAR_TABLE (table)->contents[0];
        if (! SUB_CHAR_TABLE_P (sub))
          return sub;
        sub = XSUB_CHAR_TABLE (sub)->contents[0];
        if (! SUB_CHAR_TABLE_P (sub))
          return sub;
        val = XSUB_CHAR_TABLE (sub)->contents[0];
        if (UNIPROP_TABLE_P (table) && UNIPROP_COMPRESSED_FORM_P (val))
          val = uniprop_table_uncompress (sub, 0);
        return val;
      }") " "))
             "DEFUN: unsupported char_table_ascii")
    (require (= (join (cc-tokens (slice s c d)) " ") (join (cc-tokens "
      static void
      sub_char_table_set (Lisp_Object table, int c, Lisp_Object val, bool is_uniprop)
      {
        struct Lisp_Sub_Char_Table *tbl = XSUB_CHAR_TABLE (table);
        int depth = tbl->depth, min_char = tbl->min_char;
        int i = CHARTAB_IDX (c, depth, min_char);
        Lisp_Object sub;
        if (depth == 3)
          set_sub_char_table_contents (table, i, val);
        else
          {
            sub = tbl->contents[i];
            if (! SUB_CHAR_TABLE_P (sub))
              {
                if (is_uniprop && UNIPROP_COMPRESSED_FORM_P (sub))
                  sub = uniprop_table_uncompress (table, i);
                else
                  {
                    sub = make_sub_char_table (depth + 1,
                                               min_char + i * chartab_chars[depth],
                                               sub);
                    set_sub_char_table_contents (table, i, sub);
                  }
              }
            sub_char_table_set (sub, c, val, is_uniprop);
          }
      }
      void
      char_table_set (Lisp_Object table, int c, Lisp_Object val)
      {
        struct Lisp_Char_Table *tbl = XCHAR_TABLE (table);
        if (ASCII_CHAR_P (c)
            && SUB_CHAR_TABLE_P (tbl->ascii))
          set_sub_char_table_contents (tbl->ascii, c, val);
        else
          {
            int i = CHARTAB_IDX (c, 0, 0);
            Lisp_Object sub;
            sub = tbl->contents[i];
            if (! SUB_CHAR_TABLE_P (sub))
              {
                sub = make_sub_char_table (1, i * chartab_chars[0], sub);
                set_char_table_contents (table, i, sub);
              }
            sub_char_table_set (sub, c, val, UNIPROP_TABLE_P (table));
            if (ASCII_CHAR_P (c))
              set_char_table_ascii (table, char_table_ascii (table));
          }
      }
      static void
      sub_char_table_set_range (Lisp_Object table, int from, int to, Lisp_Object val,
                                bool is_uniprop)
      {
        struct Lisp_Sub_Char_Table *tbl = XSUB_CHAR_TABLE (table);
        int depth = tbl->depth, min_char = tbl->min_char;
        int chars_in_block = chartab_chars[depth];
        int i, c, lim = chartab_size[depth];
        if (from < min_char)
          from = min_char;
        i = CHARTAB_IDX (from, depth, min_char);
        c = min_char + chars_in_block * i;
        for (; i < lim; i++, c += chars_in_block)
          {
            if (c > to)
              break;
            if (from <= c && c + chars_in_block - 1 <= to)
              set_sub_char_table_contents (table, i, val);
            else
              {
                Lisp_Object sub = tbl->contents[i];
                if (! SUB_CHAR_TABLE_P (sub))
                  {
                    if (is_uniprop && UNIPROP_COMPRESSED_FORM_P (sub))
                      sub = uniprop_table_uncompress (table, i);
                    else
                      {
                        sub = make_sub_char_table (depth + 1, c, sub);
                        set_sub_char_table_contents (table, i, sub);
                      }
                  }
                sub_char_table_set_range (sub, from, to, val, is_uniprop);
              }
          }
      }
      void
      char_table_set_range (Lisp_Object table, int from, int to, Lisp_Object val)
      {
        struct Lisp_Char_Table *tbl = XCHAR_TABLE (table);
        if (from == to)
          char_table_set (table, from, val);
        else
          {
            bool is_uniprop = UNIPROP_TABLE_P (table);
            int lim = CHARTAB_IDX (to, 0, 0);
            int i, c;
            for (i = CHARTAB_IDX (from, 0, 0), c = i * chartab_chars[0]; i <= lim;
                 i++, c += chartab_chars[0])
              {
                if (c > to)
                  break;
                if (from <= c && c + chartab_chars[0] - 1 <= to)
                  set_char_table_contents (table, i, val);
                else
                  {
                    Lisp_Object sub = tbl->contents[i];
                    if (! SUB_CHAR_TABLE_P (sub))
                      {
                        sub = make_sub_char_table (1, i * chartab_chars[0], sub);
                        set_char_table_contents (table, i, sub);
                      }
                    sub_char_table_set_range (sub, from, to, val, is_uniprop);
                  }
              }
            if (ASCII_CHAR_P (from))
              set_char_table_ascii (table, char_table_ascii (table));
          }
      }") " "))
             "DEFUN: unsupported character table writes")
    (require (= (join (cc-tokens (slice s b endcopy)) " ") (join (cc-tokens "
      static Lisp_Object
      copy_sub_char_table (Lisp_Object table)
      {
        int depth = XSUB_CHAR_TABLE (table)->depth;
        int min_char = XSUB_CHAR_TABLE (table)->min_char;
        Lisp_Object copy = make_sub_char_table (depth, min_char, Qnil);
        int i;
        for (i = 0; i < chartab_size[depth]; i++)
          {
            Lisp_Object val = XSUB_CHAR_TABLE (table)->contents[i];
            set_sub_char_table_contents
              (copy, i, SUB_CHAR_TABLE_P (val) ? copy_sub_char_table (val) : val);
          }
        return copy;
      }
      Lisp_Object
      copy_char_table (Lisp_Object table)
      {
        int size = PVSIZE (table);
        Lisp_Object copy = make_nil_vector (size);
        XSETPVECTYPE (XVECTOR (copy), PVEC_CHAR_TABLE);
        set_char_table_defalt (copy, XCHAR_TABLE (table)->defalt);
        set_char_table_parent (copy, XCHAR_TABLE (table)->parent);
        set_char_table_purpose (copy, XCHAR_TABLE (table)->purpose);
        for (int i = 0; i < chartab_size[0]; i++)
          set_char_table_contents
            (copy, i,
             (SUB_CHAR_TABLE_P (XCHAR_TABLE (table)->contents[i])
              ? copy_sub_char_table (XCHAR_TABLE (table)->contents[i])
              : XCHAR_TABLE (table)->contents[i]));
        set_char_table_ascii (copy, char_table_ascii (copy));
        size -= CHAR_TABLE_STANDARD_SLOTS;
        for (int i = 0; i < size; i++)
          set_char_table_extras (copy, i, XCHAR_TABLE (table)->extras[i]);
        XSETCHAR_TABLE (copy, XCHAR_TABLE (copy));
        return copy;
      }") " "))
             "DEFUN: unsupported copy_char_table")
    (require (= (join (cc-tokens (slice s endcopy c)) " ") (join (cc-tokens "
      static inline Lisp_Object
      char_table_ref_simple (Lisp_Object table, int idx, int c, int *from, int *to,
                             Lisp_Object defalt, bool is_uniprop, bool is_subtable)
      {
        Lisp_Object val = is_subtable ?
          XSUB_CHAR_TABLE (table)->contents[idx]:
          XCHAR_TABLE (table)->contents[idx];
        if (is_uniprop && UNIPROP_COMPRESSED_FORM_P (val))
          val = uniprop_table_uncompress (table, idx);
        if (SUB_CHAR_TABLE_P (val))
          val = sub_char_table_ref_and_range (val, c, from, to,
                                              defalt, is_uniprop);
        else if (NILP (val))
          val = defalt;
        return val;
      }
      static Lisp_Object
      sub_char_table_ref_and_range (Lisp_Object table, int c, int *from, int *to,
                                    Lisp_Object defalt, bool is_uniprop)
      {
        struct Lisp_Sub_Char_Table *tbl = XSUB_CHAR_TABLE (table);
        int depth = tbl->depth, min_char = tbl->min_char;
        int chartab_idx = CHARTAB_IDX (c, depth, min_char), idx;
        Lisp_Object val
          = char_table_ref_simple (table, chartab_idx, c, from, to,
                                   defalt, is_uniprop, true);
        idx = chartab_idx;
        while (idx > 0 && *from < min_char + idx * chartab_chars[depth])
          {
            c = min_char + idx * chartab_chars[depth] - 1;
            idx--;
            Lisp_Object this_val
              = char_table_ref_simple (table, idx, c, from, to,
                                       defalt, is_uniprop, true);
            if (! EQ (this_val, val))
              {
                *from = c + 1;
                break;
              }
          }
        while (((c = (chartab_idx + 1) * chartab_chars[depth])
                < chartab_chars[depth - 1])
               && (c += min_char) <= *to)
          {
            chartab_idx++;
            Lisp_Object this_val
              = char_table_ref_simple (table, chartab_idx, c, from, to,
                                       defalt, is_uniprop, true);
            if (! EQ (this_val, val))
              {
                *to = c - 1;
                break;
              }
          }
        return val;
      }
      Lisp_Object
      char_table_ref_and_range (Lisp_Object table, int c, int *from, int *to)
      {
        struct Lisp_Char_Table *tbl = XCHAR_TABLE (table);
        int chartab_idx = CHARTAB_IDX (c, 0, 0);
        bool is_uniprop = UNIPROP_TABLE_P (table);
        if (*from < 0)
          *from = 0;
        if (*to < 0)
          *to = MAX_CHAR;
        Lisp_Object val
          = char_table_ref_simple (table, chartab_idx, c, from, to,
                                   tbl->defalt, is_uniprop, false);
        int idx = chartab_idx;
        while (*from < idx * chartab_chars[0])
          {
            c = idx * chartab_chars[0] - 1;
            idx--;
            Lisp_Object this_val
              = char_table_ref_simple (table, idx, c, from, to,
                                       tbl->defalt, is_uniprop, false);
            if (! EQ (this_val, val))
              {
                *from = c + 1;
                break;
              }
          }
        while (*to >= (chartab_idx + 1) * chartab_chars[0])
          {
            chartab_idx++;
            c = chartab_idx * chartab_chars[0];
            Lisp_Object this_val
              = char_table_ref_simple (table, chartab_idx, c, from, to,
                                       tbl->defalt, is_uniprop, false);
            if (! EQ (this_val, val))
              {
                *to = c - 1;
                break;
              }
          }
        return val;
      }") " "))
             "DEFUN: unsupported char_table_ref_and_range")
    (put out "(defun lp_dp_copy_char_table ((table item)) item (lp_dp_ct_clone table))")
    (put out "(defun lp_dp_char_table_set ((table item) (c i64) (value item)) item
                (lp_dp_ct_update table c c value))")
    (put out "(defun lp_dp_char_table_set_range ((table item) (lo i64) (hi i64) (value item)) item
                (lp_dp_ct_update table lo hi value))")
    (let* ((decl (cc-find s "\nstatic Lisp_Object\nsub_char_table_ref_and_range (" 0))
           (after (+ 1 (cc-find s ";" decl))))
      (require (= (join (cc-tokens (slice s decl after)) " ")
                  (join (cc-tokens "static Lisp_Object sub_char_table_ref_and_range
                                    (Lisp_Object, int, int *, int *, Lisp_Object, bool);") " "))
               "DEFUN: unsupported range declaration")
      (cat4 (slice s 0 decl) (slice s after a) "\n"
            (slice s d (bytes s))))))

(defun dp-chartab-optimize ((s str)) str
  (let* ((a (cc-find s "\nstatic Lisp_Object\noptimize_sub_char_table (" 0))
         (b (cc-find s "\nDEFUN (\"optimize-char-table\"," a)))
    (require (= (join (cc-tokens (slice s a b)) " ") (join (cc-tokens "
      static Lisp_Object
      optimize_sub_char_table (Lisp_Object table, Lisp_Object test)
      {
        struct Lisp_Sub_Char_Table *tbl = XSUB_CHAR_TABLE (table);
        int i, depth = tbl->depth;
        Lisp_Object elt, this;
        bool optimizable;
        elt = XSUB_CHAR_TABLE (table)->contents[0];
        if (SUB_CHAR_TABLE_P (elt))
          {
            elt = optimize_sub_char_table (elt, test);
            set_sub_char_table_contents (table, 0, elt);
          }
        optimizable = SUB_CHAR_TABLE_P (elt) ? 0 : 1;
        for (i = 1; i < chartab_size[depth]; i++)
          {
            this = XSUB_CHAR_TABLE (table)->contents[i];
            if (SUB_CHAR_TABLE_P (this))
              {
                this = optimize_sub_char_table (this, test);
                set_sub_char_table_contents (table, i, this);
              }
            if (optimizable
                && (NILP (test) ? NILP (Fequal (this, elt))
                    : EQ (test, Qeq) ? !EQ (this, elt)
                    : NILP (calln (test, this, elt))))
              optimizable = 0;
          }
        return (optimizable ? elt : table);
      }") " "))
             "DEFUN: unsupported optimize_sub_char_table")
    (cat (slice s 0 a) (slice s b (bytes s)))))

(defun dp-chartab-map ((s str)) str
  (let* ((a (cc-find s "\n/* Map C_FUNCTION or FUNCTION over TABLE (top or sub char-table)" 0))
         (b (cc-find s "\nDEFUN (\"map-char-table\"," a)))
    (require (= (join (cc-tokens (slice s a b)) " ") (join (cc-tokens "
      static Lisp_Object
      map_sub_char_table (void (*c_function) (Lisp_Object, Lisp_Object, Lisp_Object),
                          Lisp_Object function, Lisp_Object table, Lisp_Object arg, Lisp_Object val,
                          Lisp_Object range, Lisp_Object top)
      {
        int depth;
        int min_char, max_char;
        int chars_in_block;
        int from = XFIXNUM (XCAR (range)), to = XFIXNUM (XCDR (range));
        int i, c;
        bool is_uniprop = UNIPROP_TABLE_P (top);
        uniprop_decoder_t decoder = UNIPROP_GET_DECODER (top);
        if (SUB_CHAR_TABLE_P (table))
          {
            struct Lisp_Sub_Char_Table *tbl = XSUB_CHAR_TABLE (table);
            depth = tbl->depth;
            min_char = tbl->min_char;
            max_char = min_char + chartab_chars[depth - 1] - 1;
          }
        else
          {
            depth = 0;
            min_char = 0;
            max_char = MAX_CHAR;
          }
        chars_in_block = chartab_chars[depth];
        if (to < max_char)
          max_char = to;
        if (from <= min_char)
          i = 0;
        else
          i = (from - min_char) / chars_in_block;
        for (c = min_char + chars_in_block * i; c <= max_char;
             i++, c += chars_in_block)
          {
            Lisp_Object this = (SUB_CHAR_TABLE_P (table)
                                ? XSUB_CHAR_TABLE (table)->contents[i]
                                : XCHAR_TABLE (table)->contents[i]);
            int nextc = c + chars_in_block;
            if (is_uniprop && UNIPROP_COMPRESSED_FORM_P (this))
              this = uniprop_table_uncompress (table, i);
            if (SUB_CHAR_TABLE_P (this))
              {
                if (to >= nextc)
                  XSETCDR (range, make_fixnum (nextc - 1));
                val = map_sub_char_table (c_function, function, this, arg,
                                          val, range, top);
              }
            else
              {
                if (NILP (this))
                  this = XCHAR_TABLE (top)->defalt;
                if (!EQ (val, this))
                  {
                    bool different_value = 1;
                    if (NILP (val))
                      {
                        if (! NILP (XCHAR_TABLE (top)->parent))
                          {
                            Lisp_Object parent = XCHAR_TABLE (top)->parent;
                            Lisp_Object temp = XCHAR_TABLE (parent)->parent;
                            set_char_table_parent (parent, Qnil);
                            val = CHAR_TABLE_REF (parent, from);
                            set_char_table_parent (parent, temp);
                            XSETCDR (range, make_fixnum (c - 1));
                            val = map_sub_char_table (c_function, function,
                                                      parent, arg, val, range,
                                                      parent);
                            if (EQ (val, this))
                              different_value = 0;
                          }
                      }
                    if (! NILP (val) && different_value)
                      {
                        XSETCDR (range, make_fixnum (c - 1));
                        if (EQ (XCAR (range), XCDR (range)))
                          {
                            if (c_function)
                              (*c_function) (arg, XCAR (range), val);
                            else
                              {
                                if (decoder)
                                  val = decoder (top, val);
                                calln (function, XCAR (range), val);
                              }
                          }
                        else
                          {
                            if (c_function)
                              (*c_function) (arg, range, val);
                            else
                              {
                                if (decoder)
                                  val = decoder (top, val);
                                calln (function, range, val);
                              }
                          }
                      }
                    val = this;
                    from = c;
                    XSETCAR (range, make_fixnum (c));
                  }
              }
            XSETCDR (range, make_fixnum (to));
          }
        return val;
      }
      void
      map_char_table (void (*c_function) (Lisp_Object, Lisp_Object, Lisp_Object),
                      Lisp_Object function, Lisp_Object table, Lisp_Object arg)
      {
        Lisp_Object range, val, parent;
        uniprop_decoder_t decoder = UNIPROP_GET_DECODER (table);
        range = Fcons (make_fixnum (0), make_fixnum (MAX_CHAR));
        parent = XCHAR_TABLE (table)->parent;
        val = XCHAR_TABLE (table)->ascii;
        if (SUB_CHAR_TABLE_P (val))
          val = XSUB_CHAR_TABLE (val)->contents[0];
        val = map_sub_char_table (c_function, function, table, arg, val, range,
                                  table);
        while (NILP (val) && ! NILP (XCHAR_TABLE (table)->parent))
          {
            Lisp_Object temp;
            int from = XFIXNUM (XCAR (range));
            parent = XCHAR_TABLE (table)->parent;
            temp = XCHAR_TABLE (parent)->parent;
            set_char_table_parent (parent, Qnil);
            val = CHAR_TABLE_REF (parent, from);
            set_char_table_parent (parent, temp);
            val = map_sub_char_table (c_function, function, parent, arg, val, range,
                                      parent);
            table = parent;
          }
        if (! NILP (val))
          {
            if (EQ (XCAR (range), XCDR (range)))
              {
                if (c_function)
                  (*c_function) (arg, XCAR (range), val);
                else
                  {
                    if (decoder)
                      val = decoder (table, val);
                    calln (function, XCAR (range), val);
                  }
              }
            else
              {
                if (c_function)
                  (*c_function) (arg, range, val);
                else
                  {
                    if (decoder)
                      val = decoder (table, val);
                    calln (function, range, val);
                  }
              }
          }
      }") " "))
             "DEFUN: unsupported character table enumeration")
    (cat (slice s 0 a) (slice s b (bytes s)))))

(defun dp-charset-helpers ((s str)) str
  (let* ((a (cc-find s "\nstatic void\nmap_sub_char_table_for_charset (" 0))
         (b (+ 2 (cc-find s "\n}" (cc-find s "\nvoid\nmap_char_table_for_charset (" a)))))
    (require (= (join (cc-tokens (slice s a b)) " ") (join (cc-tokens "
      static void
      map_sub_char_table_for_charset (void (*c_function) (Lisp_Object, Lisp_Object),
                                      Lisp_Object function, Lisp_Object table, Lisp_Object arg,
                                      Lisp_Object range, struct charset *charset,
                                      unsigned from, unsigned to)
      {
        struct Lisp_Sub_Char_Table *tbl = XSUB_CHAR_TABLE (table);
        int i, c = tbl->min_char, depth = tbl->depth;
        if (depth < 3)
          for (i = 0; i < chartab_size[depth]; i++, c += chartab_chars[depth])
            {
              Lisp_Object this;
              this = tbl->contents[i];
              if (SUB_CHAR_TABLE_P (this))
                map_sub_char_table_for_charset (c_function, function, this, arg,
                                                range, charset, from, to);
              else
                {
                  if (! NILP (XCAR (range)))
                    {
                      XSETCDR (range, make_fixnum (c - 1));
                      if (c_function)
                        (*c_function) (arg, range);
                      else
                        calln (function, range, arg);
                    }
                  XSETCAR (range, Qnil);
                }
            }
        else
          for (i = 0; i < chartab_size[depth]; i++, c++)
            {
              Lisp_Object this;
              unsigned code;
              this = tbl->contents[i];
              if (NILP (this)
                  || (charset
                      && (code = ENCODE_CHAR (charset, c),
                          (code < from || code > to))))
                {
                  if (! NILP (XCAR (range)))
                    {
                      XSETCDR (range, make_fixnum (c - 1));
                      if (c_function)
                        (*c_function) (arg, range);
                      else
                        calln (function, range, arg);
                      XSETCAR (range, Qnil);
                    }
                }
              else
                {
                  if (NILP (XCAR (range)))
                    XSETCAR (range, make_fixnum (c));
                }
            }
      }
      void
      map_char_table_for_charset (void (*c_function) (Lisp_Object, Lisp_Object),
                                  Lisp_Object function, Lisp_Object table, Lisp_Object arg,
                                  struct charset *charset,
                                  unsigned from, unsigned to)
      {
        Lisp_Object range;
        int c, i;
        range = Fcons (Qnil, Qnil);
        for (i = 0, c = 0; i < chartab_size[0]; i++, c += chartab_chars[0])
          {
            Lisp_Object this;
            this = XCHAR_TABLE (table)->contents[i];
            if (SUB_CHAR_TABLE_P (this))
              map_sub_char_table_for_charset (c_function, function, this, arg,
                                              range, charset, from, to);
            else
              {
                if (! NILP (XCAR (range)))
                  {
                    XSETCDR (range, make_fixnum (c - 1));
                    if (c_function)
                      (*c_function) (arg, range);
                    else
                      calln (function, range, arg);
                  }
                XSETCAR (range, Qnil);
              }
          }
        if (! NILP (XCAR (range)))
          {
            XSETCDR (range, make_fixnum (c - 1));
            if (c_function)
              (*c_function) (arg, range);
            else
              calln (function, range, arg);
          }
      }") " "))
             "DEFUN: unsupported charset range enumeration")
    (cat (slice s 0 a) (slice s b (bytes s)))))

(defun dp-chartab-unicode ((s str)) str
  (let* ((pre (cc-find s "\nstatic const int chartab_chars[4]" 0))
         (first (cc-find s "\nDEFUN (\"make-char-table\"," pre))
         (a (cc-find s "\nstatic Lisp_Object\nuniprop_decode_value_run_length (" first))
         (b (cc-find s "\nDEFUN (\"unicode-property-table-internal\"," a))
         (c (cc-find s "\nLisp_Object\nget_unicode_property (" b))
         (d (cc-find s "\nDEFUN (\"get-unicode-property-internal\"," c)))
    (require (= (join (cc-tokens (slice s pre first)) " ") (join (cc-tokens "
      static const int chartab_chars[4] =
        { (1 << (CHARTAB_SIZE_BITS_1 + CHARTAB_SIZE_BITS_2 + CHARTAB_SIZE_BITS_3)),
          (1 << (CHARTAB_SIZE_BITS_2 + CHARTAB_SIZE_BITS_3)),
          (1 << CHARTAB_SIZE_BITS_3),
          1 };
      static const int chartab_bits[4] =
        { (CHARTAB_SIZE_BITS_1 + CHARTAB_SIZE_BITS_2 + CHARTAB_SIZE_BITS_3),
          (CHARTAB_SIZE_BITS_2 + CHARTAB_SIZE_BITS_3),
          CHARTAB_SIZE_BITS_3,
          0 };
      #define CHARTAB_IDX(c, depth, min_char)         \\
        (((c) - (min_char)) >> chartab_bits[(depth)])
      typedef Lisp_Object (*uniprop_decoder_t) (Lisp_Object, Lisp_Object);
      typedef Lisp_Object (*uniprop_encoder_t) (Lisp_Object, Lisp_Object);
      static uniprop_decoder_t uniprop_get_decoder (Lisp_Object);
      #define UNIPROP_TABLE_P(TABLE)                                  \\
        (EQ (XCHAR_TABLE (TABLE)->purpose, Qchar_code_property_table) \\
         && CHAR_TABLE_EXTRA_SLOTS (XCHAR_TABLE (TABLE)) == 5)
      #define UNIPROP_GET_DECODER(TABLE)      \\
        (UNIPROP_TABLE_P (TABLE) ? uniprop_get_decoder (TABLE) : NULL)
      #define UNIPROP_COMPRESSED_FORM_P(OBJ)  \\
        (STRINGP (OBJ) && SCHARS (OBJ) > 0    \\
         && ((SREF (OBJ, 0) == 1 || (SREF (OBJ, 0) == 2))))
      static void
      CHECK_CHAR_TABLE (Lisp_Object x)
      {
        CHECK_TYPE (CHAR_TABLE_P (x), Qchar_table_p, x);
      }
      static void
      set_char_table_ascii (Lisp_Object table, Lisp_Object val)
      {
        XCHAR_TABLE (table)->ascii = val;
      }
      static void
      set_char_table_parent (Lisp_Object table, Lisp_Object val)
      {
        XCHAR_TABLE (table)->parent = val;
      }") " "))
             "DEFUN: unsupported character table geometry")
    (require (= (join (cc-tokens (slice s a b)) " ") (join (cc-tokens "
      static Lisp_Object
      uniprop_decode_value_run_length (Lisp_Object table, Lisp_Object value)
      {
        if (VECTORP (XCHAR_TABLE (table)->extras[4]))
          {
            Lisp_Object valvec = XCHAR_TABLE (table)->extras[4];
            if (XFIXNUM (value) >= 0 && XFIXNUM (value) < ASIZE (valvec))
              value = AREF (valvec, XFIXNUM (value));
          }
        return value;
      }
      static uniprop_decoder_t uniprop_decoder [] =
        { uniprop_decode_value_run_length };
      static const int uniprop_decoder_count = ARRAYELTS (uniprop_decoder);
      static uniprop_decoder_t
      uniprop_get_decoder (Lisp_Object table)
      {
        EMACS_INT i;
        if (! FIXNUMP (XCHAR_TABLE (table)->extras[1]))
          return NULL;
        i = XFIXNUM (XCHAR_TABLE (table)->extras[1]);
        if (i < 0 || i >= uniprop_decoder_count)
          return NULL;
        return uniprop_decoder[i];
      }
      static Lisp_Object
      uniprop_encode_value_character (Lisp_Object table, Lisp_Object value)
      {
        if (! NILP (value) && ! CHARACTERP (value))
          wrong_type_argument (Qintegerp, value);
        return value;
      }
      static Lisp_Object
      uniprop_encode_value_run_length (Lisp_Object table, Lisp_Object value)
      {
        Lisp_Object *value_table = XVECTOR (XCHAR_TABLE (table)->extras[4])->contents;
        int i, size = ASIZE (XCHAR_TABLE (table)->extras[4]);
        for (i = 0; i < size; i++)
          if (EQ (value, value_table[i]))
            break;
        if (i == size)
          wrong_type_argument (build_string (\"Unicode property value\"), value);
        return make_fixnum (i);
      }
      static Lisp_Object
      uniprop_encode_value_numeric (Lisp_Object table, Lisp_Object value)
      {
        Lisp_Object *value_table = XVECTOR (XCHAR_TABLE (table)->extras[4])->contents;
        int i, size = ASIZE (XCHAR_TABLE (table)->extras[4]);
        CHECK_FIXNUM (value);
        for (i = 0; i < size; i++)
          if (EQ (value, value_table[i]))
            break;
        value = make_fixnum (i);
        if (i == size)
          set_char_table_extras (table, 4,
                                 CALLN (Fvconcat,
                                        XCHAR_TABLE (table)->extras[4],
                                        make_vector (1, value)));
        return make_fixnum (i);
      }
      static uniprop_encoder_t uniprop_encoder[] =
        { uniprop_encode_value_character,
          uniprop_encode_value_run_length,
          uniprop_encode_value_numeric };
      static const int uniprop_encoder_count = ARRAYELTS (uniprop_encoder);
      static uniprop_decoder_t
      uniprop_get_encoder (Lisp_Object table)
      {
        EMACS_INT i;
        if (! FIXNUMP (XCHAR_TABLE (table)->extras[2]))
          return NULL;
        i = XFIXNUM (XCHAR_TABLE (table)->extras[2]);
        if (i < 0 || i >= uniprop_encoder_count)
          return NULL;
        return uniprop_encoder[i];
      }
      Lisp_Object
      uniprop_table (Lisp_Object prop)
      {
        Lisp_Object val, table, result;
        val = Fassq (prop, Vchar_code_property_alist);
        if (! CONSP (val))
          return Qnil;
        table = XCDR (val);
        if (STRINGP (table))
          {
            AUTO_STRING (intl, \"international/\");
            result = save_match_data_load (concat2 (intl, table), Qt, Qt, Qt, Qt);
            if (NILP (result))
              return Qnil;
            table = XCDR (val);
          }
        if (! CHAR_TABLE_P (table)
            || ! UNIPROP_TABLE_P (table))
          return Qnil;
        val = XCHAR_TABLE (table)->extras[1];
        if (FIXNUMP (val)
            ? (XFIXNUM (val) < 0 || XFIXNUM (val) >= uniprop_decoder_count)
            : ! NILP (val))
          return Qnil;
        set_char_table_ascii (table, char_table_ascii (table));
        return table;
      }") " "))
             "DEFUN: unsupported Unicode property codecs")
    (require (= (join (cc-tokens (slice s c d)) " ") (join (cc-tokens "
      Lisp_Object
      get_unicode_property (Lisp_Object char_table, int ch)
      {
        Lisp_Object val = CHAR_TABLE_REF (char_table, ch);
        uniprop_decoder_t decoder = uniprop_get_decoder (char_table);
        return (decoder ? decoder (char_table, val) : val);
      }") " "))
             "DEFUN: unsupported get_unicode_property")
    (cat4 (slice s 0 pre) (slice s first a) (slice s b c) (slice s d (bytes s)))))

(defun dp-cons-helpers ((src str)) str
  (let* ((a (cc-find src "\nvoid\nfree_cons (" 0))
         (b (cc-find src "\nDEFUN (\"cons\"," a))
         (c (cc-find src "\nLisp_Object\nlist1 (" b))
         (d (cc-find src "\nDEFUN (\"list\"," c)))
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      void
      free_cons (struct Lisp_Cons *ptr)
      {
        ptr->u.s.u.chain = cons_free_list;
        ptr->u.s.car = dead_object ();
        cons_free_list = ptr;
        ptrdiff_t nbytes = sizeof *ptr;
        tally_consing (-nbytes);
        ASAN_POISON_CONS (ptr);
      }") " ")) "DEFUN: unsupported free_cons")
    (require (= (join (cc-tokens (slice src c d)) " ") (join (cc-tokens "
      Lisp_Object
      list1 (Lisp_Object arg1)
      {
        return Fcons (arg1, Qnil);
      }
      Lisp_Object
      list2 (Lisp_Object arg1, Lisp_Object arg2)
      {
        return Fcons (arg1, Fcons (arg2, Qnil));
      }
      Lisp_Object
      list3 (Lisp_Object arg1, Lisp_Object arg2, Lisp_Object arg3)
      {
        return Fcons (arg1, Fcons (arg2, Fcons (arg3, Qnil)));
      }
      Lisp_Object
      list4 (Lisp_Object arg1, Lisp_Object arg2, Lisp_Object arg3, Lisp_Object arg4)
      {
        return Fcons (arg1, Fcons (arg2, Fcons (arg3, Fcons (arg4, Qnil))));
      }
      Lisp_Object
      list5 (Lisp_Object arg1, Lisp_Object arg2, Lisp_Object arg3, Lisp_Object arg4,
             Lisp_Object arg5)
      {
        return Fcons (arg1, Fcons (arg2, Fcons (arg3, Fcons (arg4,
                                                             Fcons (arg5, Qnil)))));
      }
      static Lisp_Object
      cons_listn (ptrdiff_t count, Lisp_Object arg, va_list ap)
      {
        eassume (0 < count);
        Lisp_Object val = Fcons (arg, Qnil);
        Lisp_Object tail = val;
        for (ptrdiff_t i = 1; i < count; i++)
          {
            Lisp_Object elem = Fcons (va_arg (ap, Lisp_Object), Qnil);
            XSETCDR (tail, elem);
            tail = elem;
          }
        return val;
      }
      Lisp_Object
      listn (ptrdiff_t count, Lisp_Object arg1, ...)
      {
        va_list ap;
        va_start (ap, arg1);
        Lisp_Object val = cons_listn (count, arg1, ap);
        va_end (ap);
        return val;
      }") " ")) "DEFUN: unsupported list constructors")
    (let* ((s (cat4 (slice src 0 a) "
extern void lp_cons_sweep (struct Lisp_Cons *);
" (slice src b c) (slice src d (bytes src))))
           (s (cc-replace s "static struct cons_block *cons_block;" "struct cons_block *cons_block;"))
           (s (cc-replace s "static int cons_block_index = CONS_BLOCK_SIZE;" "int cons_block_index = CONS_BLOCK_SIZE;")))
      (cc-replace s "static struct Lisp_Cons *cons_free_list;" "struct Lisp_Cons *cons_free_list;"))))

(defun dp-vector-pool ((src str)) str
  (let* ((a (cc-find src "\nstatic struct Lisp_Vector *\nnext_vector (" 0))
         (b (cc-find src "\n/* This value is balanced well enough" a))
         (c (cc-find src "\nstatic ptrdiff_t\nVINDEX (" 0))
         (d (cc-find src "\n/* This internal type is used to maintain the list of large vectors" c))
         (e (cc-find src "\nstatic void\nsetup_on_free_list (" 0))
         (f (cc-find src "\n/* Memory footprint in bytes of a pseudovector" e))
         (g (cc-find src "\nstatic struct Lisp_Vector *\nallocate_vector_from_block (ptrdiff_t nbytes)\n{" 0))
         (h (cc-find src "\n/* Nonzero if VECTOR pointer is valid pointer inside BLOCK." g))
         (s (cat4 (slice src 0 a) (slice src b c) (slice src d e)
                  (cat3 "
extern void setup_on_free_list (struct Lisp_Vector *, ptrdiff_t);
extern struct vector_block *allocate_vector_block (void);
" (slice src f g) (slice src h (bytes src)))))
         (s (cc-replace s "static struct vector_block *vector_blocks;" "struct vector_block *vector_blocks;"))
         (s (cc-replace s "static struct Lisp_Vector *vector_free_lists[" "struct Lisp_Vector *vector_free_lists["))
         (s (cc-replace s "static ptrdiff_t last_inserted_vector_free_idx =" "ptrdiff_t last_inserted_vector_free_idx =")))
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      static struct Lisp_Vector *
      next_vector (struct Lisp_Vector *v)
      {
        return XUNTAG (v->contents[0], Lisp_Int0, struct Lisp_Vector);
      }
      static void
      set_next_vector (struct Lisp_Vector *v, struct Lisp_Vector *p)
      {
        v->contents[0] = make_lisp_ptr (p, Lisp_Int0);
      }") " "))
             "DEFUN: unsupported next_vector")
    (require (= (join (cc-tokens (slice src c d)) " ") (join (cc-tokens "
      static ptrdiff_t
      VINDEX (ptrdiff_t nbytes)
      {
        eassume (VBLOCK_BYTES_MIN <= nbytes);
        return (nbytes - VBLOCK_BYTES_MIN) / roundup_size;
      }") " "))
             "DEFUN: unsupported VINDEX")
    (require (= (join (cc-tokens (slice src e f)) " ") (join (cc-tokens "
      static void
      setup_on_free_list (struct Lisp_Vector *v, ptrdiff_t nbytes)
      {
        eassume (header_size <= nbytes);
        ptrdiff_t nwords = (nbytes - header_size) / word_size;
        XSETPVECTYPESIZE (v, PVEC_FREE, 0, nwords);
        eassert (nbytes % roundup_size == 0);
        ptrdiff_t vindex = VINDEX (nbytes);
        vindex = min(vindex, VECTOR_FREE_LIST_ARRAY_SIZE - 1);
        set_next_vector (v, vector_free_lists[vindex]);
        ASAN_POISON_VECTOR_CONTENTS (v, nbytes - header_size);
        vector_free_lists[vindex] = v;
        last_inserted_vector_free_idx = vindex;
      }
      static struct vector_block *
      allocate_vector_block (void)
      {
        struct vector_block *block = xmalloc (sizeof *block);
      #ifndef GC_MALLOC_CHECK
        mem_insert (block->data, block->data + VECTOR_BLOCK_BYTES,
                    MEM_TYPE_VECTOR_BLOCK);
      #endif
        block->next = vector_blocks;
        vector_blocks = block;
        return block;
      }
      static struct Lisp_Vector *
      allocate_vector_from_block (ptrdiff_t nbytes);") " "))
             "DEFUN: unsupported setup_on_free_list")
    (require (= (join (cc-tokens (slice src g h)) " ") (join (cc-tokens "
      static struct Lisp_Vector *
      allocate_vector_from_block (ptrdiff_t nbytes)
      {
        struct Lisp_Vector *vector;
        struct vector_block *block;
        size_t index, restbytes;
        eassume (VBLOCK_BYTES_MIN <= nbytes && nbytes <= VBLOCK_BYTES_MAX);
        eassume (nbytes % roundup_size == 0);
        index = VINDEX (nbytes);
        if (vector_free_lists[index])
          {
            vector = vector_free_lists[index];
            ASAN_UNPOISON_VECTOR_CONTENTS (vector, nbytes - header_size);
            vector_free_lists[index] = next_vector (vector);
            return vector;
          }
        for (index = max (VINDEX (nbytes + VBLOCK_BYTES_MIN),
                          last_inserted_vector_free_idx);
             index < VECTOR_FREE_LIST_ARRAY_SIZE; index++)
          if (vector_free_lists[index])
            {
              vector = vector_free_lists[index];
              size_t vector_nbytes = pseudovector_nbytes (&vector->header);
              eassert (vector_nbytes > nbytes);
              ASAN_UNPOISON_VECTOR_CONTENTS (vector, nbytes - header_size);
              vector_free_lists[index] = next_vector (vector);
              restbytes = vector_nbytes - nbytes;
              eassert (restbytes % roundup_size == 0);
      #if GC_ASAN_POISON_OBJECTS
              __asan_unpoison_memory_region (ADVANCE (vector, nbytes),
                                             restbytes);
      #endif
              setup_on_free_list (ADVANCE (vector, nbytes), restbytes);
              return vector;
            }
        block = allocate_vector_block ();
        vector = (struct Lisp_Vector *) block->data;
        restbytes = VECTOR_BLOCK_BYTES - nbytes;
        if (restbytes >= VBLOCK_BYTES_MIN)
          {
            eassert (restbytes % roundup_size == 0);
            setup_on_free_list (ADVANCE (vector, nbytes), restbytes);
          }
        return vector;
      }") " "))
             "DEFUN: unsupported allocate_vector_from_block")
    s))

(defun dp-bits-alloc ((src str)) str
  (let* ((a (cc-find src "\nLisp_Object\nbool_vector_fill (" 0))
         (b (cc-find src "\nDEFUN (\"make-bool-vector\"," a)))
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      Lisp_Object
      bool_vector_fill (Lisp_Object a, Lisp_Object init)
      {
        EMACS_INT nbits = bool_vector_size (a);
        if (0 < nbits)
          {
            unsigned char *data = bool_vector_uchar_data (a);
            int pattern = NILP (init) ? 0 : (1 << BOOL_VECTOR_BITS_PER_CHAR) - 1;
            ptrdiff_t nbytes = bool_vector_bytes (nbits);
            int last_mask = ~ (~0u << ((nbits - 1) % BOOL_VECTOR_BITS_PER_CHAR + 1));
            memset (data, pattern, nbytes - 1);
            data[nbytes - 1] = pattern & last_mask;
          }
        return a;
      }
      Lisp_Object
      make_clear_bool_vector (EMACS_INT nbits, bool clearit)
      {
        eassert (0 <= nbits && nbits <= BOOL_VECTOR_LENGTH_MAX);
        Lisp_Object val;
        ptrdiff_t words = bool_vector_words (nbits);
        ptrdiff_t word_bytes = words * sizeof (bits_word);
        ptrdiff_t needed_elements = ((bool_header_size - header_size + word_bytes
                                      + word_size - 1)
                                     / word_size);
        struct Lisp_Bool_Vector *p
          = (struct Lisp_Bool_Vector *) allocate_clear_vector (needed_elements,
                                                               clearit);
        if (!clearit && nbits % BITS_PER_BITS_WORD != 0)
          p->data[words - 1] = 0;
        XSETVECTOR (val, p);
        XSETPVECTYPESIZE (XVECTOR (val), PVEC_BOOL_VECTOR, 0, 0);
        p->size = nbits;
        return val;
      }
      Lisp_Object
      make_uninit_bool_vector (EMACS_INT nbits)
      {
        return make_clear_bool_vector (nbits, false);
      }") " ")) "DEFUN: unsupported bool vector alloc")
    (cat (slice src 0 a) (slice src b (bytes src)))))

(defun dp-bits-data ((src str)) str
  (let* ((start (cc-find src "\nstatic AVOID\nwrong_length_argument (" 0))
         (end (cc-find src "\nAVOID\nwrong_type_argument (" start))
         (a (cc-find src "\nstatic bits_word\nbool_vector_spare_mask (" 0))
         (b (cc-find src "\nDEFUN (\"bool-vector-exclusive-or\"," a)))
    (require (= (join (cc-tokens (slice src start end)) " ") (join (cc-tokens "
      static AVOID wrong_length_argument (Lisp_Object a1, Lisp_Object a2, Lisp_Object a3)
      {
        Lisp_Object size1 = make_fixnum (bool_vector_size (a1));
        Lisp_Object size2 = make_fixnum (bool_vector_size (a2));
        if (NILP (a3)) xsignal2 (Qwrong_length_argument, size1, size2);
        else xsignal3 (Qwrong_length_argument, size1, size2, make_fixnum (bool_vector_size (a3)));
      }") " ")) "DEFUN: unsupported bool vector length error")
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      static bits_word
      bool_vector_spare_mask (EMACS_INT nr_bits)
      {
        return (((bits_word) 1) << (nr_bits % BITS_PER_BITS_WORD)) - 1;
      }
      enum bool_vector_op { bool_vector_exclusive_or,
                            bool_vector_union,
                            bool_vector_intersection,
                            bool_vector_set_difference,
                            bool_vector_subsetp };
      static Lisp_Object
      bool_vector_binop_driver (Lisp_Object a,
                                Lisp_Object b,
                                Lisp_Object dest,
                                enum bool_vector_op op)
      {
        EMACS_INT nr_bits;
        bits_word *adata, *bdata, *destdata;
        ptrdiff_t i = 0;
        ptrdiff_t nr_words;
        CHECK_BOOL_VECTOR (a);
        CHECK_BOOL_VECTOR (b);
        nr_bits = bool_vector_size (a);
        if (bool_vector_size (b) != nr_bits)
          wrong_length_argument (a, b, dest);
        nr_words = bool_vector_words (nr_bits);
        adata = bool_vector_data (a);
        bdata = bool_vector_data (b);
        if (NILP (dest))
          {
            dest = make_uninit_bool_vector (nr_bits);
            destdata = bool_vector_data (dest);
          }
        else
          {
            CHECK_BOOL_VECTOR (dest);
            destdata = bool_vector_data (dest);
            if (bool_vector_size (dest) != nr_bits)
              wrong_length_argument (a, b, dest);
            switch (op)
              {
              case bool_vector_exclusive_or:
                for (; i < nr_words; i++)
                  if (destdata[i] != (adata[i] ^ bdata[i]))
                    goto set_dest;
                break;
              case bool_vector_subsetp:
                for (; i < nr_words; i++)
                  if (adata[i] &~ bdata[i])
                    return Qnil;
                return Qt;
              case bool_vector_union:
                for (; i < nr_words; i++)
                  if (destdata[i] != (adata[i] | bdata[i]))
                    goto set_dest;
                break;
              case bool_vector_intersection:
                for (; i < nr_words; i++)
                  if (destdata[i] != (adata[i] & bdata[i]))
                    goto set_dest;
                break;
              case bool_vector_set_difference:
                for (; i < nr_words; i++)
                  if (destdata[i] != (adata[i] &~ bdata[i]))
                    goto set_dest;
                break;
              }
            return Qnil;
          }
       set_dest:
        switch (op)
          {
          case bool_vector_exclusive_or:
            for (; i < nr_words; i++)
              destdata[i] = adata[i] ^ bdata[i];
            break;
          case bool_vector_union:
            for (; i < nr_words; i++)
              destdata[i] = adata[i] | bdata[i];
            break;
          case bool_vector_intersection:
            for (; i < nr_words; i++)
              destdata[i] = adata[i] & bdata[i];
            break;
          case bool_vector_set_difference:
            for (; i < nr_words; i++)
              destdata[i] = adata[i] &~ bdata[i];
            break;
          default:
            eassume (0);
          }
        return dest;
      }") " ")) "DEFUN: unsupported bool vector data")
    (cat3 (slice src 0 start) (slice src end a) (slice src b (bytes src)))))

(defun dp-vector-storage ((src str)) str
  (let* ((a (cc-find src "\nstatic struct Lisp_Vector *\nallocate_vectorlike (" 0))
         (b (cc-find src "\nstruct Lisp_Vector *\nallocate_pseudovector (" a)))
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      static struct Lisp_Vector *
      allocate_vectorlike (ptrdiff_t len, bool clearit)
      {
        eassert (0 < len && len <= VECTOR_ELTS_MAX);
        ptrdiff_t nbytes = header_size + len * word_size;
        struct Lisp_Vector *p;
      #ifdef DOUG_LEA_MALLOC
        if (!mmap_lisp_allowed_p ())
          mallopt (M_MMAP_MAX, 0);
      #endif
        if (nbytes <= VBLOCK_BYTES_MAX)
          {
            p = allocate_vector_from_block (vroundup (nbytes));
            if (clearit)
              memclear (p, nbytes);
          }
        else
          {
            struct large_vector *lv = lisp_malloc (large_vector_offset + nbytes,
                                                   clearit, MEM_TYPE_VECTORLIKE);
            lv->next = large_vectors;
            large_vectors = lv;
            p = large_vector_vec (lv);
          }
      #ifdef DOUG_LEA_MALLOC
        if (!mmap_lisp_allowed_p ())
          mallopt (M_MMAP_MAX, MMAP_MAX_AREAS);
      #endif
        tally_consing (nbytes);
        vector_cells_consed += len;
        return p;
      }
      static struct Lisp_Vector *
      allocate_clear_vector (ptrdiff_t len, bool clearit)
      {
        if (len == 0)
          return XVECTOR (zero_vector);
        if (VECTOR_ELTS_MAX < len)
          memory_full (SIZE_MAX);
        struct Lisp_Vector *v = allocate_vectorlike (len, clearit);
        v->header.size = len;
        return v;
      }
      struct Lisp_Vector *
      allocate_vector (ptrdiff_t len)
      {
        return allocate_clear_vector (len, false);
      }
      struct Lisp_Vector *
      allocate_nil_vector (ptrdiff_t len)
      {
        return allocate_clear_vector (len, true);
      }") " ")) "DEFUN: unsupported vector storage")
    (let* ((s (cat (slice src 0 a) (slice src b (bytes src))))
           (s (cc-replace s "static struct Lisp_Vector *allocate_clear_vector (ptrdiff_t, bool);" ""))
           (s (cc-replace s "allocate_vectorlike (protosize, false)" "allocate_vector (protosize)")))
      s)))

(defun dp-vector-allocation ((src str)) str
  (let* ((a (cc-find src "\nstruct Lisp_Vector *\nallocate_pseudovector (" 0))
         (b (cc-find src "\nstruct buffer *\nallocate_buffer (" a))
         (c (cc-find src "\nstatic struct Lisp_Vector *\nallocate_record (" 0))
         (d (cc-find src "\nDEFUN (\"make-record\"," c))
         (e (cc-find src "\nLisp_Object\nmake_vector (" 0))
         (f (cc-find src "\nDEFUN (\"vector\"," e)))
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      struct Lisp_Vector *
      allocate_pseudovector (int memlen, int lisplen,
                             int zerolen, enum pvec_type tag)
      {
        enum { size_max = (1 << PSEUDOVECTOR_SIZE_BITS) - 1 };
        enum { rest_max = (1 << PSEUDOVECTOR_REST_BITS) - 1 };
        static_assert (size_max + rest_max <= VECTOR_ELTS_MAX);
        eassert (0 <= tag && tag <= PVEC_TAG_MAX);
        eassert (0 <= lisplen && lisplen <= zerolen && zerolen <= memlen);
        eassert (lisplen <= size_max);
        eassert (memlen <= size_max + rest_max);
        struct Lisp_Vector *v = allocate_vectorlike (memlen, false);
        memclear (v->contents, zerolen * word_size);
        XSETPVECTYPESIZE (v, tag, lisplen, memlen - lisplen);
        return v;
      }") " "))
             "DEFUN: unsupported allocate_pseudovector")
    (require (= (join (cc-tokens (slice src c d)) " ") (join (cc-tokens "
      static struct Lisp_Vector *
      allocate_record (EMACS_INT count)
      {
        if (count > PSEUDOVECTOR_SIZE_MASK)
          error (\"Attempt to allocate a record of %\"pI\"d slots; max is %d\",
                 count, PSEUDOVECTOR_SIZE_MASK);
        struct Lisp_Vector *p = allocate_vectorlike (count, false);
        p->header.size = count;
        XSETPVECTYPE (p, PVEC_RECORD);
        return p;
      }") " "))
             "DEFUN: unsupported allocate_record")
    (require (= (join (cc-tokens (slice src e f)) " ") (join (cc-tokens "
      Lisp_Object
      make_vector (ptrdiff_t length, Lisp_Object init)
      {
        bool clearit = NIL_IS_ZERO && NILP (init);
        struct Lisp_Vector *p = allocate_clear_vector (length, clearit);
        if (!clearit)
          for (ptrdiff_t i = 0; i < length; i++)
            p->contents[i] = init;
        return make_lisp_ptr (p, Lisp_Vectorlike);
      }") " "))
             "DEFUN: unsupported make_vector")
    (cat4 (slice src 0 a) (slice src b c) (slice src d e) (slice src f (bytes src)))))

(defun dp-marker-allocation ((src str)) str
  (let* ((a (cc-find src "\nLisp_Object\nbuild_marker (" 0))
         (b (+ 2 (cc-find src "\n}" a))))
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      Lisp_Object
      build_marker (struct buffer *buf, ptrdiff_t charpos, ptrdiff_t bytepos)
      {
        eassert (BUFFER_LIVE_P (buf));
        eassert (charpos <= bytepos);
        struct Lisp_Marker *m = ALLOCATE_PLAIN_PSEUDOVECTOR (struct Lisp_Marker,
                                                             PVEC_MARKER);
        m->buffer = buf;
        m->charpos = charpos;
        m->bytepos = bytepos;
        m->insertion_type = 0;
        m->need_adjustment = 0;
        m->next = BUF_MARKERS (buf);
        BUF_MARKERS (buf) = m;
        return make_lisp_ptr (m, Lisp_Vectorlike);
      }") " "))
             "DEFUN: unsupported build_marker")
    (cat (slice src 0 a) (slice src b (bytes src)))))

(defun dp-marker-helpers ((src str)) str
  (let* ((a (cc-find src "\nstatic void\nattach_marker (" 0))
         (b (cc-find src "\nDEFUN (\"set-marker\"," a))
         (c (cc-find src "\nLisp_Object\nset_marker_restricted (" b))
         (d (cc-find src "\nDEFUN (\"copy-marker\"," c)))
    (require (= (join (cc-tokens (slice src a b)) " ") (join (cc-tokens "
      static void
      attach_marker (struct Lisp_Marker *m, struct buffer *b,
                     ptrdiff_t charpos, ptrdiff_t bytepos)
      {
        if (BUF_Z (b) == BUF_Z_BYTE (b))
          eassert (charpos == bytepos);
        else
          eassert (charpos <= bytepos);
        m->charpos = charpos;
        m->bytepos = bytepos;
        if (m->buffer != b)
          {
            unchain_marker (m);
            m->buffer = b;
            m->next = BUF_MARKERS (b);
            BUF_MARKERS (b) = m;
          }
      }
      static struct buffer *
      live_buffer (Lisp_Object buffer)
      {
        struct buffer *b = decode_buffer (buffer);
        return BUFFER_LIVE_P (b) ? b : NULL;
      }
      static Lisp_Object
      set_marker_internal (Lisp_Object marker, Lisp_Object position,
                           Lisp_Object buffer, bool restricted)
      {
        struct Lisp_Marker *m;
        struct buffer *b = live_buffer (buffer);
        CHECK_MARKER (marker);
        m = XMARKER (marker);
        if (NILP (position)
            || (MARKERP (position) && !XMARKER (position)->buffer)
            || !b)
          unchain_marker (m);
        else if (MARKERP (position) && b == XMARKER (position)->buffer
                 && b == m->buffer)
          {
            m->bytepos = XMARKER (position)->bytepos;
            m->charpos = XMARKER (position)->charpos;
          }
        else
          {
            register ptrdiff_t charpos, bytepos;
            if (FIXNUMP (position))
              {
      #if EMACS_INT_MAX > PTRDIFF_MAX
                EMACS_INT cpos = XFIXNUM (position);
                if (cpos > PTRDIFF_MAX)
                  cpos = PTRDIFF_MAX;
                charpos = cpos;
                bytepos = -1;
      #else
                charpos = XFIXNUM (position), bytepos = -1;
      #endif
              }
            else if (MARKERP (position))
              {
                charpos = XMARKER (position)->charpos;
                bytepos = XMARKER (position)->bytepos;
              }
            else
              wrong_type_argument (Qinteger_or_marker_p, position);
            charpos = clip_to_bounds
              (restricted ? BUF_BEGV (b) : BUF_BEG (b), charpos,
               restricted ? BUF_ZV (b) : BUF_Z (b));
            if (bytepos == -1
                || !(MARKERP (position) && XMARKER (position)->buffer == b))
              bytepos = buf_charpos_to_bytepos (b, charpos);
            else
              bytepos = clip_to_bounds
                (restricted ? BUF_BEGV_BYTE (b) : BUF_BEG_BYTE (b),
                 bytepos, restricted ? BUF_ZV_BYTE (b) : BUF_Z_BYTE (b));
            attach_marker (m, b, charpos, bytepos);
          }
      #ifdef HAVE_TEXT_CONVERSION
        if (m->buffer
            && EQ (marker, BVAR (m->buffer, mark))
            && !NILP (BVAR (m->buffer, mark_active))
            && buffer_window_count (m->buffer))
          bset_redisplay (m->buffer);
      #endif
        return marker;
      }") " "))
             "DEFUN: unsupported marker attachment")
    (require (= (join (cc-tokens (slice src c d)) " ") (join (cc-tokens "
      Lisp_Object
      set_marker_restricted (Lisp_Object marker, Lisp_Object position,
                             Lisp_Object buffer)
      {
        return set_marker_internal (marker, position, buffer, true);
      }
      Lisp_Object
      set_marker_both (Lisp_Object marker, Lisp_Object buffer,
                       ptrdiff_t charpos, ptrdiff_t bytepos)
      {
        register struct Lisp_Marker *m;
        register struct buffer *b = live_buffer (buffer);
        CHECK_MARKER (marker);
        m = XMARKER (marker);
        if (b)
          attach_marker (m, b, charpos, bytepos);
        else
          unchain_marker (m);
        return marker;
      }
      Lisp_Object
      set_marker_restricted_both (Lisp_Object marker, Lisp_Object buffer,
                                  ptrdiff_t charpos, ptrdiff_t bytepos)
      {
        register struct Lisp_Marker *m;
        register struct buffer *b = live_buffer (buffer);
        CHECK_MARKER (marker);
        m = XMARKER (marker);
        if (b)
          {
            attach_marker
              (m, b,
               clip_to_bounds (BUF_BEGV (b), charpos, BUF_ZV (b)),
               clip_to_bounds (BUF_BEGV_BYTE (b), bytepos, BUF_ZV_BYTE (b)));
          }
        else
          unchain_marker (m);
        return marker;
      }
      void
      detach_marker (Lisp_Object marker)
      {
        Fset_marker (marker, Qnil, Qnil);
      }
      void
      unchain_marker (register struct Lisp_Marker *marker)
      {
        register struct buffer *b = marker->buffer;
        if (b)
          {
            register struct Lisp_Marker *tail, **prev;
            eassert (BUFFER_LIVE_P (b));
            marker->buffer = NULL;
            prev = &BUF_MARKERS (b);
            for (tail = BUF_MARKERS (b); tail; prev = &tail->next, tail = *prev)
              if (marker == tail)
                {
                  if (*prev == BUF_MARKERS (b))
                    {
                      if (tail->next && b->text != tail->next->buffer->text)
                        emacs_abort ();
                    }
                  *prev = tail->next;
                  break;
                }
            eassert (tail != NULL);
          }
      }
      ptrdiff_t
      marker_position (Lisp_Object marker)
      {
        register struct Lisp_Marker *m = XMARKER (marker);
        register struct buffer *buf = m->buffer;
        if (!buf)
          error (\"Marker does not point anywhere\");
        eassert (BUF_BEG (buf) <= m->charpos && m->charpos <= BUF_Z (buf));
        return m->charpos;
      }
      ptrdiff_t
      marker_byte_position (Lisp_Object marker)
      {
        register struct Lisp_Marker *m = XMARKER (marker);
        register struct buffer *buf = m->buffer;
        if (!buf)
          error (\"Marker does not point anywhere\");
        eassert (BUF_BEG_BYTE (buf) <= m->bytepos && m->bytepos <= BUF_Z_BYTE (buf));
        return m->bytepos;
      }") " "))
             "DEFUN: unsupported marker chain")
    (cat3 (slice src 0 a) (slice src b c) (slice src d (bytes src)))))

; Rules are immutable across files. Only the parameter bindings of each
; individual DEFUN extend a private copy of the macro environment.
(defun dp-context () node
  (let ((ctx (two "" (dp-files) (dp-field-index))))
    (push! ctx (dp-macros)) ctx))

(defun dp-file ((src str) (row node) (out node) (ctx node)) str
  (let ((s (if (= (head row) "fns.c")
             (let* ((lists (dp-length-helpers src out))
                    (positions (dp-position-helpers lists out))
                    (ranges (dp-subarray-helper positions out)))
               (dp-order-helper (dp-both-helper ranges out) out))
             (cond ((= (head row) "alloc.c") (dp-marker-allocation (dp-vector-allocation (dp-vector-storage (dp-vector-pool (dp-cons-helpers (dp-bits-alloc src)))))))
                   ((= (head row) "data.c") (dp-bits-data src))
                   ((= (head row) "marker.c") (dp-marker-helpers src))
                   ((= (head row) "buffer.c") (dp-buffer-helpers src))
                   ((= (head row) "casefiddle.c") (dp-case-helpers src))
                   ((= (head row) "chartab.c")
                    (let* ((helpers (dp-chartab-helpers src out))
                           (stores (dp-chartab-stores helpers out))
                           (maps (dp-chartab-map (dp-chartab-optimize stores))))
                      (dp-chartab-unicode (dp-charset-helpers maps))))
                   ((= (head row) "casetab.c") (dp-ct-helpers src out))
                   (else src))))
        (fields (if (or (= (head row) "data.c") (= (head row) "window.c") (= (head row) "frame.c") (= (head row) "process.c")
                        (= (head row) "alloc.c") (= (head row) "buffer.c") (= (head row) "marker.c") (= (head row) "editfns.c")) (at ctx 1) (node "")))
        (parts (node "")) (cursor (node "0")))
    (fold (i 1 (size row)) (k 0)
      (let ((span (if (or (= (get row i) "list") (= (get row i) "vector") (= (get row i) "record") (= (get row i) "bool-vector"))
                      (dp-many-entry s (get row i) (pos cursor) out)
                    (dp-entry s (get row i) (pos cursor) out fields (at ctx 2)))))
        (put parts (slice s (pos cursor) (pos (at span 0))))
        (put parts ";")
        (move cursor (pos span)) 0))
    (put parts (slice s (pos cursor) (bytes s))) (join parts "")))

(defun dp-prefix ((header str)) node
  (let ((values0 (dp-values header)) (out (node "")))
    (each (dp-kinds) (lambda ((row node)) unit
      (let ((ref (lookup values0 (get row 1))))
        (require (found ref) (get row 1))
        (put out (cat4 "(defun lp_dp_" (head row) " ((x item)) i64 (if (= (lp_dp_kind x) "
                  (cat (get ref 0) ") 1 0))"))))))
    out))

(defun dp-source ((dir str)) str
  (let ((out (dp-prefix (cc-source dir "lisp.h"))) (ctx (dp-context)))
    (each (at ctx 0) (lambda ((row node)) unit
      (dp-file (cc-source dir (head row)) row out ctx) (progn0)))
    (join out "\n")))

(defun dp-selected-in ((file str) (rows node)) bool
  (fold (i 0 (size rows)) (yes false) (or yes (= file (head (at rows i))))))

(defun dp-adapt ((src str) (file str)) str
  (dp-adapt-into src file (dp-context) (node "")))

; Keep the translated definitions and the matching host declarations from
; the same validated parse. The single-file adapter discards the former.
(defun dp-adapt-into ((src str) (file str) (ctx node) (out node)) str
  (fold (i 0 (size (at ctx 0))) (s src)
    (let ((row (at (at ctx 0) i)))
      (if (/= file (head row)) s
        (let ((code (dp-file s row out ctx)))
            (cond ((= file "data.c") (cat code (dp-host)))
                  ((= file "buffer.c") (cat code "
static_assert (PVEC_BUFFER == 13 && sizeof (struct buffer) == 1064);
static_assert (offsetof (struct buffer, name_) == 8);
static_assert (offsetof (struct buffer, last_name_) == 16);
static_assert (offsetof (struct buffer, filename_) == 24);
static_assert (offsetof (struct buffer, mark_) == 72);
static_assert (offsetof (struct buffer, own_text) == 616);
static_assert (offsetof (struct buffer, text) == 760);
static_assert (offsetof (struct buffer, pt) == 768);
static_assert (offsetof (struct buffer, pt_byte) == 776);
static_assert (offsetof (struct buffer, begv) == 784);
static_assert (offsetof (struct buffer, begv_byte) == 792);
static_assert (offsetof (struct buffer, zv) == 800);
static_assert (offsetof (struct buffer, zv_byte) == 808);
static_assert (offsetof (struct buffer, base_buffer) == 816);
static_assert (offsetof (struct buffer, auto_save_modified) == 912);
static_assert (offsetof (struct buffer_text, beg) == 0);
static_assert (offsetof (struct buffer_text, gpt) == 8);
static_assert (offsetof (struct buffer_text, gpt_byte) == 24);
static_assert (offsetof (struct buffer_text, z) == 16);
static_assert (offsetof (struct buffer_text, z_byte) == 32);
static_assert (offsetof (struct buffer_text, gap_size) == 40);
static_assert (offsetof (struct buffer_text, modiff) == 48);
static_assert (offsetof (struct buffer_text, chars_modiff) == 56);
static_assert (offsetof (struct buffer_text, save_modiff) == 64);
static_assert (PVEC_THREAD == 22 && offsetof (struct thread_state, m_current_buffer) == 152);
Lisp_Object dp_buf_autosaved (void);
Lisp_Object dp_buf_autosaved (void) { return Qautosaved; }
"))
                  ((= file "alloc.c") (cat code "
#ifdef DOUG_LEA_MALLOC
# error Lispect vector storage requires the Darwin allocator
#endif
static_assert (BITS_PER_BITS_WORD == 64 && bool_header_size == 16);
static_assert (BOOL_VECTOR_LENGTH_MAX == INT64_C (2305843009213693951));
static_assert (header_size == 8 && word_size == 8 && roundup_size == 8);
static_assert (VBLOCK_BYTES_MIN == 16 && VBLOCK_BYTES_MAX == 2040);
static_assert (large_vector_offset == 8 && MEM_TYPE_VECTORLIKE == 5);
static_assert (BLOCK_ALIGN == 32768 && MEM_TYPE_CONS == 1 && LP_ARENA == 1);
static_assert (CONS_BLOCK_SIZE == 2030 && sizeof (struct cons_block) == 32744);
static_assert (offsetof (struct cons_block, gcmarkbits) == 32480);
static_assert (offsetof (struct cons_block, next) == 32736 && USHRT_MAX == 65535);
static_assert (sizeof (struct Lisp_Cons) == 16 && Lisp_String == 4 && Lisp_Cons == 3);
EMACS_INT *const dp_cons_cells_slot = &cons_cells_consed;
void *dp_cons_reserve (void);
void *dp_cons_reserve (void) { return lisp_align_malloc (sizeof (struct cons_block), MEM_TYPE_CONS); }
static_assert (MEM_TYPE_VECTOR_BLOCK == 6 && LP_VECTOR == 2 && PVEC_FREE == 1);
static_assert (VECTOR_FREE_LIST_ARRAY_SIZE == 256 && VECTOR_BLOCK_BYTES == 4088);
static_assert (sizeof (struct vector_block) == 4096 && offsetof (struct vector_block, next) == 4088);
static_assert (Lisp_Int0 == 2 && USE_LSB_TAG);
void dp_pool_access (void *, ptrdiff_t, EMACS_INT);
void dp_pool_access (void *data, ptrdiff_t bytes, EMACS_INT poison)
{
#if GC_ASAN_POISON_OBJECTS
  if (poison)
    __asan_poison_memory_region (data, bytes);
  else
    __asan_unpoison_memory_region (data, bytes);
#else
  (void) data; (void) bytes; (void) poison;
#endif
}
static_assert (VECTOR_ELTS_MAX == INT64_C (1152921504606846973));
static_assert (sizeof (vector_cells_consed) == 8 && sizeof (consing_until_gc) == 8);
struct large_vector **const dp_large_vectors_slot = &large_vectors;
EMACS_INT *const dp_vector_cells_slot = &vector_cells_consed;
static_assert (PSEUDOVECTOR_SIZE_BITS == 12 && PSEUDOVECTOR_REST_BITS == 12);
static_assert (PSEUDOVECTOR_AREA_BITS == 24 && PVEC_TAG_MAX == 35 && PVEC_RECORD == 34);
static_assert (PSEUDOVECTOR_FLAG == (INT64_C (1) << 62) && sizeof (Lisp_Object) == 8);
"))
                  ((= file "marker.c") (cat code "
#ifdef HAVE_TEXT_CONVERSION
# error Marker redisplay requires a text conversion adapter
#endif
static_assert (offsetof (struct buffer_text, markers) == 128);
static_assert (PVEC_MARKER == 3 && sizeof (struct Lisp_Marker) == 48);
static_assert (offsetof (struct Lisp_Marker, buffer) == 8);
static_assert (offsetof (struct Lisp_Marker, next) == 24);
static_assert (offsetof (struct Lisp_Marker, charpos) == 32);
static_assert (offsetof (struct Lisp_Marker, bytepos) == 40);
"))
                  ((= file "process.c") (cat code (dp-process-host)))
                  ((= file "frame.c") (cat code "
#ifndef HAVE_NS
# error Unsupported frame layout
#endif
static_assert (PVEC_FRAME == 10 && PSEUDOVECTOR_SIZE_BITS == 12);
static_assert (output_initial == 0 && output_termcap == 1 && output_x_window == 2);
static_assert (output_msdos_raw == 3 && output_w32 == 4 && output_ns == 5);
static_assert (output_pgtk == 6 && output_haiku == 7 && output_android == 8);
static_assert (offsetof (struct frame, parent_frame) == 32 && sizeof (((struct frame *) 0)->parent_frame) == 8);
static_assert (offsetof (struct frame, focus_frame) == 48 && sizeof (((struct frame *) 0)->focus_frame) == 8);
static_assert (offsetof (struct frame, root_window) == 56 && sizeof (((struct frame *) 0)->root_window) == 8);
static_assert (offsetof (struct frame, selected_window) == 64 && sizeof (((struct frame *) 0)->selected_window) == 8);
static_assert (offsetof (struct frame, old_selected_window) == 72 && sizeof (((struct frame *) 0)->old_selected_window) == 8);
static_assert (offsetof (struct frame, minibuffer_window) == 80 && sizeof (((struct frame *) 0)->minibuffer_window) == 8);
static_assert (offsetof (struct frame, id) == 224 && sizeof (((struct frame *) 0)->id) == 8);
static_assert (offsetof (struct frame, current_matrix) == 264 && sizeof (((struct frame *) 0)->current_matrix) == 8);
static_assert (offsetof (struct frame, text_cols) == 368 && sizeof (((struct frame *) 0)->text_cols) == 4);
static_assert (offsetof (struct frame, text_lines) == 372 && sizeof (((struct frame *) 0)->text_lines) == 4);
static_assert (offsetof (struct frame, text_width) == 376 && sizeof (((struct frame *) 0)->text_width) == 4);
static_assert (offsetof (struct frame, text_height) == 380 && sizeof (((struct frame *) 0)->text_height) == 4);
static_assert (offsetof (struct frame, total_cols) == 384 && sizeof (((struct frame *) 0)->total_cols) == 4);
static_assert (offsetof (struct frame, total_lines) == 388 && sizeof (((struct frame *) 0)->total_lines) == 4);
static_assert (offsetof (struct frame, pixel_width) == 392 && sizeof (((struct frame *) 0)->pixel_width) == 4);
static_assert (offsetof (struct frame, pixel_height) == 396 && sizeof (((struct frame *) 0)->pixel_height) == 4);
static_assert (offsetof (struct frame, left_pos) == 408 && sizeof (((struct frame *) 0)->left_pos) == 4);
static_assert (offsetof (struct frame, top_pos) == 412 && sizeof (((struct frame *) 0)->top_pos) == 4);
static_assert (offsetof (struct frame, child_frame_border_width) == 428 && sizeof (((struct frame *) 0)->child_frame_border_width) == 4);
static_assert (offsetof (struct frame, internal_border_width) == 432 && sizeof (((struct frame *) 0)->internal_border_width) == 4);
static_assert (offsetof (struct frame, right_divider_width) == 436 && sizeof (((struct frame *) 0)->right_divider_width) == 4);
static_assert (offsetof (struct frame, bottom_divider_width) == 440 && sizeof (((struct frame *) 0)->bottom_divider_width) == 4);
static_assert (offsetof (struct frame, left_fringe_width) == 444 && sizeof (((struct frame *) 0)->left_fringe_width) == 4);
static_assert (offsetof (struct frame, right_fringe_width) == 448 && sizeof (((struct frame *) 0)->right_fringe_width) == 4);
static_assert (offsetof (struct frame, column_width) == 464 && sizeof (((struct frame *) 0)->column_width) == 4);
static_assert (offsetof (struct frame, line_height) == 468 && sizeof (((struct frame *) 0)->line_height) == 4);
static_assert (offsetof (struct frame, terminal) == 472 && sizeof (((struct frame *) 0)->terminal) == 8);
static_assert (offsetof (struct frame, config_scroll_bar_width) == 512 && sizeof (((struct frame *) 0)->config_scroll_bar_width) == 4);
static_assert (offsetof (struct frame, config_scroll_bar_height) == 520 && sizeof (((struct frame *) 0)->config_scroll_bar_height) == 4);
EMACS_INT dp_fr_error (EMACS_INT, Lisp_Object);
EMACS_INT dp_fr_error (EMACS_INT live, Lisp_Object x)
{
  wrong_type_argument (live ? Qframe_live_p : Qframep, x);
}
Lisp_Object dp_fr_symbol (EMACS_INT);
Lisp_Object dp_fr_symbol (EMACS_INT n)
{
  switch (n)
    {
    case 2: return Qx;
    case 3: return Qpc;
    case 4: return Qw32;
    case 5: return Qns;
    case 6: return Qpgtk;
    case 7: return Qhaiku;
    case 8: return Qandroid;
    case 9: return Qicon;
    default: emacs_abort ();
    }
}
"))
                  ((= file "window.c") (dp-window-host code))
                  ((= file "charset.c") (cat code "
static_assert (UINT_MAX == 4294967295U && sizeof (struct charset) == 320);
static_assert (offsetof (struct charset, id) == 0
               && offsetof (struct charset, min_code) == 100
               && offsetof (struct charset, max_code) == 104);
static_assert (sizeof (struct charset_table) == 24
               && offsetof (struct charset_table, start) == 0
               && offsetof (struct charset_table, size) == 8
               && offsetof (struct charset_table, used) == 12);
EMACS_INT dp_cs_lookup (Lisp_Object);
unsigned dp_host_encode (struct charset *, int);

EMACS_INT
dp_cs_lookup (Lisp_Object object)
{
  ptrdiff_t i = CHARSET_SYMBOL_HASH_INDEX (object);
  if (i < 0) return -1;
  Lisp_Object attrs = HASH_VALUE (XHASH_TABLE (Vcharset_hash_table), i);
  return XFIXNAT (CHARSET_ATTR_ID (attrs));
}
unsigned
dp_host_encode (struct charset *cs, int c)
{
  return ENCODE_CHAR (cs, c);
}
"))
                  ((= file "chartab.c") (cat code "
static_assert (PVEC_SUB_CHAR_TABLE == 33 && SUB_CHAR_TABLE_OFFSET == 1);
static_assert (offsetof (struct Lisp_Sub_Char_Table, depth) == 8);
static_assert (offsetof (struct Lisp_Sub_Char_Table, min_char) == 12);
static_assert (offsetof (struct Lisp_Sub_Char_Table, contents) == 16);
static_assert (CHARTAB_SIZE_BITS_0 == 6 && CHARTAB_SIZE_BITS_1 == 4
               && CHARTAB_SIZE_BITS_2 == 5 && CHARTAB_SIZE_BITS_3 == 7);
static_assert (offsetof (struct Lisp_Char_Table, ascii) == 32);
static_assert (offsetof (struct Lisp_Char_Table, contents) == 40);
Lisp_Object dp_uc_registry (void);
Lisp_Object dp_uc_registry (void) { return Vchar_code_property_alist; }
Lisp_Object dp_ct_eq_symbol (void);
Lisp_Object dp_ct_eq_symbol (void) { return Qeq; }
Lisp_Object dp_ct_unicode (void);
Lisp_Object dp_ct_unicode (void) { return Qchar_code_property_table; }
static_assert (CHAR_TABLE_STANDARD_SLOTS == 68 && PSEUDOVECTOR_SIZE_MASK == 4095);
static_assert (offsetof (struct Lisp_Char_Table, parent) == 16);
static_assert (offsetof (struct Lisp_Char_Table, purpose) == 24);
static_assert (offsetof (struct Lisp_Char_Table, extras) == 552);
Lisp_Object dp_ct_capacity (Lisp_Object);
Lisp_Object dp_ct_capacity (Lisp_Object purpose)
{
  return Fget (purpose, Qchar_table_extra_slots);
}
"))
                  ((= file "fns.c") (cat code "
static_assert (USHRT_WIDTH == 16 && INT_WIDTH == 32);
static_assert (SMALL_LIST_LEN_MAX == 127 && ULONG_WIDTH == 64);
static_assert (PVEC_BIGNUM == 2 && PVEC_RECORD == 34 && PVEC_CHAR_TABLE == 32);
static_assert (offsetof (struct Lisp_Bignum, value) == 8);
static_assert (offsetof (struct Lisp_Bignum, value[0]._mp_size) == 12);
static_assert (sizeof (((struct Lisp_Bignum *) 0)->value[0]._mp_size) == 4);
static_assert (offsetof (struct Lisp_Bool_Vector, data) == 16 && BOOL_VECTOR_BITS_PER_CHAR == 8);
static_assert (offsetof (struct Lisp_String, u.s.data) == 24);
static_assert (offsetof (struct Lisp_String, u.s.intervals) == 16);
static_assert (offsetof (struct interval, up) == 32 && offsetof (struct interval, plist) == 48);
static_assert (sizeof (struct interval) == 56 && sizeof (void *) == 8);
EMACS_INT dp_bad_index (EMACS_INT, Lisp_Object);
EMACS_INT dp_bad_index (EMACS_INT kind, Lisp_Object value)
{
  wrong_type_argument (kind == 0 ? Qintegerp : kind == 1 ? Qarrayp : kind == 2 ? Qcharacterp : kind == 3 ? Qsymbolp : kind == 4 ? Qchar_or_string_p : kind == 5 ? Qcase_table_p : kind == 6 ? Qchar_table_p : kind == 7 ? Qwholenump : kind == 8 ? Qcharsetp : kind == 9 ? Qprocessp : kind == 10 ? Qbufferp : kind == 11 ? Qmarkerp : kind == 12 ? Qinteger_or_marker_p : Qbool_vector_p, value);
}
static_assert (offsetof (struct Lisp_String, u.s.size) == 0);
static_assert (offsetof (struct Lisp_Bool_Vector, size) == 8 && PVEC_BOOL_VECTOR == 12);
EMACS_INT dp_bad_length (EMACS_INT, Lisp_Object);
EMACS_INT dp_bad_length (EMACS_INT kind, Lisp_Object value)
{
  wrong_type_argument (kind == 0 ? Qsequencep : kind == 1 ? Qfixnump : Qstringp, value);
}
EMACS_INT dp_poll (void);
EMACS_INT dp_poll (void) { maybe_quit (); return 0; }
"))
                  (else code)))))))

(defun dp-host () str
  "
EMACS_INT dp_bits_wrong (Lisp_Object, Lisp_Object, Lisp_Object);
EMACS_INT dp_bits_wrong (Lisp_Object size1, Lisp_Object size2, Lisp_Object size3)
{
  if (NILP (size3)) xsignal2 (Qwrong_length_argument, size1, size2);
  else xsignal3 (Qwrong_length_argument, size1, size2, size3);
}
static_assert (USE_LSB_TAG && INTTYPEBITS == 2 && NIL_IS_ZERO && iQt == 1);
static_assert (Lisp_Symbol == 0 && Lisp_Int0 == 2 && Lisp_Int1 == 6 && Lisp_Cons == 3);
static_assert (Lisp_String == 4 && Lisp_Vectorlike == 5 && Lisp_Float == 7);
static_assert (sizeof (Lisp_Object) == 8 && sizeof (struct Lisp_Symbol) == 48);
static_assert (offsetof (struct Lisp_String, u.s.size_byte) == 8 && MAX_CHAR == 4194303);
static_assert (offsetof (struct Lisp_Cons, u.s.car) == 0 && offsetof (struct Lisp_Cons, u.s.u.cdr) == 8);
static_assert (PSEUDOVECTOR_SIZE_MASK == 4095 && PSEUDOVECTOR_FLAG == (1LL << 62));
static_assert (PSEUDOVECTOR_AREA_BITS == 24 && PVEC_TYPE_MASK == (63 << 24));
static_assert (PVEC_SYMBOL_WITH_POS == 6 && PVEC_CLOSURE == 31 && CLOSURE_CODE == 1);
static_assert (offsetof (struct Lisp_Symbol, u.s.name) == 8);
static_assert (offsetof (struct Lisp_Symbol_With_Pos, sym) == 8);
static_assert (offsetof (struct Lisp_Vector, contents) == 8);
EMACS_INT dp_positions (void);
EMACS_INT dp_positions (void) { return symbols_with_pos_enabled ? 1 : 0; }
AVOID lp_wrong_list (Lisp_Object);
AVOID lp_wrong_cons (Lisp_Object);
AVOID lp_wrong_list (Lisp_Object x) { wrong_type_argument (Qlistp, x); }
AVOID lp_wrong_cons (Lisp_Object x) { wrong_type_argument (Qconsp, x); }
")

(defun dp-many-export ((name str)) bool
  (or (= name "lp_dp_export_flist") (= name "lp_dp_export_fvector") (= name "lp_dp_export_frecord") (= name "lp_dp_export_fbool_vector")))

(defun dp-export ((d node)) unit
  (let* ((label (get d 1)) (offset (bytes "lp_dp_export_f"))
         (name (cat "F" (slice label offset (bytes label)))) (args (node "")))
    (each (at d 2) (lambda ((p node)) unit (put args (cat "i64 %p_" (head p)))))
    (if (dp-many-export label)
        (progn
          (print (cat3 "define i64 @" name "(i64 %n, ptr %args) {"))
          ; Flist's while (nargs > 0) returns nil without reading args
          ; for nonpositive counts, including -1 during Emacs bootstrap.
          (when (= name "Flist")
            (print "%empty = icmp sle i64 %n, 0
br i1 %empty, label %nil, label %positive
nil:
ret i64 0
positive:"))
          (print (cat3 "%count = call i64 @ml_" label "(i64 %n)"))
          (print "%same = icmp eq i64 %count, %n
br i1 %same, label %copy, label %invalid
invalid:
call void @abort()
unreachable
copy:")
          (cond ((= name "Flist") (print "%result = call i64 @dp_cons_args(i64 %n, ptr %args)"))
                ((= name "Fbool_vector") (print "%result = call i64 @dp_bits_args(i64 %n, ptr %args)"))
                (else
            (print (cat3 "%result = call i64 @dp_vec_args(i64 %n, ptr %args, i64 "
                         (if (= name "Frecord") "1" "0") ")")))))
      (progn
        (print (cat4 "define i64 @" name "(" (cat (join args ", ") ") {")))
        (print (cat4 "%result = call i64 @ml_" label "(" (cat (join args ", ") ")")))))
    (print "ret i64 %result\n}")))

; The allocation operation is only legal as the second argument of
; the measuring loop's transition to the writing pass.
(defun dp-case-allocation ((x node) (allowed bool)) unit
  (when (group? x)
    (let ((op (head x)))
      (when (= op "dp_case_new")
        (require allowed "E_BORROW: casing allocation escapes"))
      (fold (i 0 (size x)) (k 0)
        (dp-case-allocation (at x i) (and (= op "lp_dp_case_run") (= i 2))) 0)
      (progn0))))

(defun dp-ir ((src str)) unit
  (let ((defs (read-all src)) (fields (dp-field-index)) (ops (read-all "let* if + - * = /= < <= > >= logand and or shr")))
    (each (dp-specs) (lambda ((row node)) unit (put ops (head row))))
    (each defs (lambda ((d node)) unit
      (require (and (iv-arity d "defun" 4) (begins (get d 1) "lp_dp_")
                    (or (= (get d 3) "i64") (= (get d 3) "item")))
               "DEFUN: invalid definition")
      (when (or (= (get d 1) "lp_dp_string_char_to_byte") (= (get d 1) "lp_dp_string_byte_to_char"))
        (require (and (= (get d 3) "i64") (= (iv-text (at d 2)) "((s item) (index i64))"))
                 "DEFUN: invalid string index ABI"))
      (dp-case-allocation (at d 4) false)
      (when (= (get d 1) "lp_dp_loop_try")
        (require (and (= (get d 3) "i64")
                      (= (iv-text (at d 2)) "((test item) (body item) (env item))"))
                 "DEFUN: invalid lexical loop ABI"))
      (when (= (get d 1) "lp_dp_cs_next")
        (require (and (= (get d 3) "i64")
                      (= (iv-text (at d 2)) "((table item) (range item) (pos i64) (id i64) (lo i64) (hi i64))"))
                 "DEFUN: invalid charset iterator ABI"))
      (when (= (get d 1) "lp_dp_mk_coord")
        (require (and (= (get d 3) "i64") (= (iv-text (at d 2)) "((marker item) (byte i64))"))
                 "DEFUN: invalid marker coord ABI"))
      (when (= (get d 1) "lp_dp_mk_both")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((obj item) (arg item) (pos i64) (bytepos i64) (restricted i64))"))
                 "DEFUN: invalid marker both ABI"))
      (when (= (get d 1) "lp_dp_mk_move")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((obj item) (position item) (arg item) (restricted i64))"))
                 "DEFUN: invalid marker move ABI"))
      (when (= (get d 1) "lp_dp_mk_detach")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((marker item))"))
                 "DEFUN: invalid marker detach ABI"))
      (when (or (= (get d 1) "lp_dp_pool_pick") (= (get d 1) "lp_dp_pool_index")
                (= (get d 1) "lp_dp_pool_remainder"))
        (require (and (= (get d 3) "i64")
                      (= (iv-text (at d 2))
                         (cond ((= (get d 1) "lp_dp_pool_pick") "((need i64))")
                               ((= (get d 1) "lp_dp_pool_index") "((bytes i64))")
                               (else "((bytes i64) (need i64))"))))
                 "DEFUN: invalid vector pool ABI"))
      (when (or (= (get d 1) "lp_dp_bits_alloc") (= (get d 1) "lp_dp_bits_fill"))
        (require (and (= (get d 3) "item")
                      (= (iv-text (at d 2)) (if (= (get d 1) "lp_dp_bits_alloc")
                           "((n i64) (clear i64))" "((obj item) (init item))")))
                 "DEFUN: invalid bool vector ABI"))
      (when (= (get d 1) "lp_dp_vec_storage")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((n i64) (clear i64))"))
                 "DEFUN: invalid vector storage ABI"))
      (when (= (get d 1) "lp_dp_pv_new")
        (require (and (= (get d 3) "item")
                      (= (iv-text (at d 2)) "((words i64) (traced i64) (clear i64) (kind i64))"))
                 "DEFUN: invalid pseudovector ABI"))
      (when (= (get d 1) "lp_dp_vec_make")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((n i64) (init item))"))
                 "DEFUN: invalid vector ABI"))
      (when (= (get d 1) "lp_dp_mk_build")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((buffer item) (pos i64) (bytepos i64))"))
                 "DEFUN: invalid marker build ABI"))
      (when (= (get d 1) "lp_dp_uc_lookup")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((prop item))"))
                 "DEFUN: invalid Unicode property lookup ABI"))
      (when (= (get d 1) "lp_dp_uc_read")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((table item) (c i64))"))
                 "DEFUN: invalid Unicode property read ABI"))
      (when (= (get d 1) "lp_dp_ct_local")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((table item) (c i64))"))
                 "DEFUN: invalid local lookup ABI"))
      (when (= (get d 1) "lp_dp_ct_limit")
        (require (and (= (get d 3) "i64")
                      (= (iv-text (at d 2)) "((table item) (c i64) (bound i64) (dir i64) (value item))"))
                 "DEFUN: invalid range limit ABI"))
      (when (= (get d 1) "lp_dp_ct_next")
        (require (and (= (get d 3) "item")
                      (= (iv-text (at d 2)) "((table item) (range item) (pos i64))"))
                 "DEFUN: invalid range iterator ABI"))
      (when (= (get d 1) "lp_dp_ct_lisp_value")
        (require (and (= (get d 3) "item")
                      (= (iv-text (at d 2)) "((table item) (value item))"))
                 "DEFUN: invalid Unicode decoder ABI"))
      (when (or (= (get d 1) "lp_dp_char_table_ascii") (= (get d 1) "lp_dp_copy_char_table"))
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((table item))"))
                 "DEFUN: invalid character table cache ABI"))
      (when (or (= (get d 1) "lp_dp_char_table_set") (= (get d 1) "lp_dp_char_table_set_range"))
        (require (and (= (get d 3) "item")
                      (= (iv-text (at d 2)) (if (= (get d 1) "lp_dp_char_table_set")
                        "((table item) (c i64) (value item))" "((table item) (lo i64) (hi i64) (value item))")))
                 "DEFUN: invalid character table store ABI"))
      (when (or (= (get d 1) "lp_dp_char_table_ref") (= (get d 1) "lp_dp_uniprop_table_uncompress"))
        (require (and (= (get d 3) "item")
                      (= (iv-text (at d 2)) (if (= (get d 1) "lp_dp_char_table_ref")
                        "((table item) (c i64))" "((table item) (i i64))")))
                 "DEFUN: invalid character table lookup ABI"))
      (when (= (get d 1) "lp_dp_make_sub_char_table")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((depth i64) (base i64) (init item))"))
                 "DEFUN: invalid subtable constructor ABI"))
      (when (= (get d 1) "lp_dp_init_casetab")
        (require (and (= (get d 3) "item") (= (iv-text (at d 2)) "((down item))"))
                 "DEFUN: invalid case table initializer"))
      (when (= (get d 1) "lp_dp_ct_visit")
        (require (and (= (get d 3) "item")
                      (= (iv-text (at d 2)) "((table item) (range item) (elt item) (action i64))"))
                 "DEFUN: invalid case table callback"))
      (when (= (get d 1) "lp_dp_case_run")
        (require (= (iv-text (at d 2))
                    "((src item) (dst item) (mode i64) (title item) (upper item) (lower item) (su item) (sd item) (st item) (i i64) (pos i64) (inside i64) (chars i64) (bytes i64))")
                 "DEFUN: invalid casing pass ABI"))
      (when (= (get d 1) "lp_dp_case_emit")
        (require (= (iv-text (at d 2)) "((dst item) (pos i64) (piece item) (width i64) (index i64))")
                 "DEFUN: invalid casing output ABI"))
      (when (= (get d 1) "lp_dp_case_bytes")
        (require (= (iv-text (at d 2))
                    "((src item) (dst item) (mode i64) (title item) (upper item) (lower item) (i i64) (n i64) (inside i64))")
                 "DEFUN: invalid casing loop ABI"))
      (when (= (get d 1) "lp_dp_string_cmp")
        (require (and (= (get d 3) "i64") (= (iv-text (at d 2)) "((x item) (y item))"))
                 "DEFUN: invalid string_cmp ABI"))
      (when (= (get d 1) "lp_dp_substring_both")
        (require (and (= (get d 3) "item")
                      (= (iv-text (at d 2)) "((seq item) (lo i64) (start i64) (hi i64) (end i64))"))
                 "DEFUN: invalid substring_both ABI"))
      (when (= (get d 1) "lp_dp_subarray_start")
        (require (and (= (get d 3) "i64") (= (iv-text (at d 2)) "((from item) (size i64))"))
                 "DEFUN: invalid subarray start ABI"))
      (when (= (get d 1) "lp_dp_validate_subarray")
        (require (and (= (get d 3) "i64")
                      (= (iv-text (at d 2)) "((seq item) (from item) (to item) (size i64) (lo i64))"))
                 "DEFUN: invalid validate_subarray ABI"))
      (when (= (get d 1) "lp_dp_list_length")
        (require (and (= (get d 3) "i64") (= (iv-text (at d 2)) "((list item))"))
                 "DEFUN: invalid list_length ABI"))
      (let ((exported (begins (get d 1) "lp_dp_export_")) (rule (lookup fields (get d 1))))
        (when (dp-many-export (get d 1))
          (require (and (= (get d 3) "i64") (= (iv-text (at d 2)) "((nargs i64))")
                        (= (iv-text (at d 4)) (if (= (get d 1) "lp_dp_export_frecord")
                           "(lp_dp_vec_count nargs 1)" "(lp_dp_vec_count nargs 0)")))
                   "DEFUN: invalid argument array ABI"))
        (when (and exported (not (dp-many-export (get d 1))))
          (require (and (begins (get d 1) "lp_dp_export_f") (= (get d 3) "item")
                        (cond ((= (get d 1) "lp_dp_export_fcons")
                               (= (iv-text (at d 2)) "((car item) (cdr item))"))
                              ((= (get d 1) "lp_dp_export_fmake_list")
                               (= (iv-text (at d 2)) "((length item) (init item))"))
                              ((= (get d 1) "lp_dp_export_fmake_record")
                               (= (iv-text (at d 2)) "((type item) (slots item) (init item))"))
                              ((or (= (get d 1) "lp_dp_export_fmake_vector") (= (get d 1) "lp_dp_export_fmake_bool_vector"))
                               (= (iv-text (at d 2)) "((length item) (init item))"))
                              ((found rule) (= (iv-text (at d 2)) (dp-field-signature (at rule 0))))
                              ((or (= (get d 1) "lp_dp_export_fcurrent_case_table")
                                   (= (get d 1) "lp_dp_export_fstandard_case_table"))
                               (= (size (at d 2)) 0))
                              ((= (get d 1) "lp_dp_export_fmap_charset_chars")
                               (= (iv-text (at d 2)) "((function item) (charset item) (arg item) (from_code item) (to_code item))"))
                              ((= (get d 1) "lp_dp_export_fmap_char_table")
                               (= (iv-text (at d 2)) "((function item) (char_table item))"))
                              ((= (get d 1) "lp_dp_export_funicode_property_table_internal")
                               (= (iv-text (at d 2)) "((prop item))"))
                              ((= (get d 1) "lp_dp_export_fget_unicode_property_internal")
                               (= (iv-text (at d 2)) "((char_table item) (ch item))"))
                              ((= (get d 1) "lp_dp_export_fput_unicode_property_internal")
                               (= (iv-text (at d 2)) "((char_table item) (ch item) (value item))"))
                              ((= (get d 1) "lp_dp_export_foptimize_char_table")
                               (= (iv-text (at d 2)) "((char_table item) (test item))"))
                              ((= (get d 1) "lp_dp_export_fchar_table_range")
                               (= (iv-text (at d 2)) "((char_table item) (range item))"))
                              ((= (get d 1) "lp_dp_export_fset_char_table_range")
                               (= (iv-text (at d 2)) "((char_table item) (range item) (value item))"))
                              ((= (get d 1) "lp_dp_export_fset_char_table_extra_slot")
                               (= (iv-text (at d 2)) "((char_table item) (n item) (value item))"))
                              ((= (get d 1) "lp_dp_export_fcompare_strings")
                               (= (iv-text (at d 2)) "((str1 item) (start1 item) (end1 item) (str2 item) (start2 item) (end2 item) (ignore_case item))"))
                              ((or (= (get d 1) "lp_dp_export_fsubstring")
                                   (= (get d 1) "lp_dp_export_fsubstring_no_properties"))
                               (= (size (at d 2)) 3))
                              (else (and (> (size (at d 2)) 0) (<= (size (at d 2)) 2))))) "DEFUN: invalid entry ABI"))
        (each (at d 2) (lambda ((p node)) unit
          (require (or (= (get p 1) "item") (and (or (not exported) (dp-many-export (get d 1))) (= (get p 1) "i64")))
                   "DEFUN: invalid argument type"))))
      (put ops (get d 1))))
    (when (found (lookup ops "lp_dp_subarray_start"))
      (require (found (lookup ops "lp_dp_validate_subarray")) "DEFUN: missing range check"))
    (each defs (lambda ((d node)) unit
      (ml-check-op (at d 4) ops)
      (ml-tail-count (at d 4) (get d 1) true) (progn0)))
    (each (nm-check-module src "defun") (lambda ((d node)) unit
      (ml-function d)
      (when (= (get d 1) "lp_dp_loop_try")
        (print "declare i64 @dp_loop_op(i64)
declare i64 @dp_loop_lexical(i64)
declare i64 @dp_loop_apply(i64, i64, i64, i64, i64, i64, i64)
declare i64 @dp_loop_collect(i64, i64, i64, i64, i64, i64, i64, i64)
define i64 @lp_try_loop(i64 %test, i64 %body, i64 %env) {
%n = call i64 @ml_lp_dp_loop_try(i64 %test, i64 %body, i64 %env)
ret i64 %n
}"))
      (when (or (= (get d 1) "lp_dp_string_char_to_byte") (= (get d 1) "lp_dp_string_byte_to_char"))
        (let ((name (get d 1)))
          (print (cat4 "define i64 @" (slice name 6 (bytes name))
                  "(i64 %s, i64 %index) {\n%result = call i64 @ml_"
                  (cat name "(i64 %s, i64 %index)\nret i64 %result\n}")))))
      (when (= (get d 1) "lp_dp_export_fmap_charset_chars")
        (print "define void @map_char_table_for_charset(ptr %cb, i64 %fn, i64 %table, i64 %arg, ptr %charset, i32 %from, i32 %to) {
%id = call i64 @dp_cs_id(ptr %charset)
%lo = zext i32 %from to i64
%hi = zext i32 %to to i64
%ignored = call i64 @dp_cs_foreign(ptr %cb, i64 %fn, i64 %table, i64 %arg, i64 %id, i64 %lo, i64 %hi)
ret void
}"))
      (when (= (get d 1) "lp_dp_export_funicode_property_table_internal")
        (print "define i64 @uniprop_table(i64 %prop) {
%v = call i64 @ml_lp_dp_uc_lookup(i64 %prop)
ret i64 %v
}"))
      (when (= (get d 1) "lp_dp_export_fget_unicode_property_internal")
        (print "define i64 @get_unicode_property(i64 %table, i32 %ch) {
%c = sext i32 %ch to i64
%v = call i64 @ml_lp_dp_uc_read(i64 %table, i64 %c)
ret i64 %v
}"))
      (when (= (get d 1) "lp_dp_export_fcons")
        (print "declare void @llvm.va_start.p0(ptr)
declare void @llvm.va_end.p0(ptr)
define void @free_cons(ptr %p) {
call void @dp_cons_retire(ptr %p, i1 true)
ret void
}
define void @lp_cons_sweep(ptr %p) {
call void @dp_cons_retire(ptr %p, i1 false)
ret void
}
define i64 @listn(i64 %n, i64 %first, ...) {
%ap = alloca ptr, align 8
call void @llvm.va_start.p0(ptr %ap)
%args = load ptr, ptr %ap, align 8
%list = call i64 @dp_cons_variadic(i64 %n, i64 %first, ptr %args)
call void @llvm.va_end.p0(ptr %ap)
ret i64 %list
}
define i64 @list1(i64 %arg1) {
%cell1 = call i64 @Fcons(i64 %arg1, i64 0)
ret i64 %cell1
}
define i64 @list2(i64 %arg1, i64 %arg2) {
%cell2 = call i64 @Fcons(i64 %arg2, i64 0)
%cell1 = call i64 @Fcons(i64 %arg1, i64 %cell2)
ret i64 %cell1
}
define i64 @list3(i64 %arg1, i64 %arg2, i64 %arg3) {
%cell3 = call i64 @Fcons(i64 %arg3, i64 0)
%cell2 = call i64 @Fcons(i64 %arg2, i64 %cell3)
%cell1 = call i64 @Fcons(i64 %arg1, i64 %cell2)
ret i64 %cell1
}
define i64 @list4(i64 %arg1, i64 %arg2, i64 %arg3, i64 %arg4) {
%cell4 = call i64 @Fcons(i64 %arg4, i64 0)
%cell3 = call i64 @Fcons(i64 %arg3, i64 %cell4)
%cell2 = call i64 @Fcons(i64 %arg2, i64 %cell3)
%cell1 = call i64 @Fcons(i64 %arg1, i64 %cell2)
ret i64 %cell1
}
define i64 @list5(i64 %arg1, i64 %arg2, i64 %arg3, i64 %arg4, i64 %arg5) {
%cell5 = call i64 @Fcons(i64 %arg5, i64 0)
%cell4 = call i64 @Fcons(i64 %arg4, i64 %cell5)
%cell3 = call i64 @Fcons(i64 %arg3, i64 %cell4)
%cell2 = call i64 @Fcons(i64 %arg2, i64 %cell3)
%cell1 = call i64 @Fcons(i64 %arg1, i64 %cell2)
ret i64 %cell1
}"))
      (when (= (get d 1) "lp_dp_export_fmake_bool_vector")
        (print "define i64 @make_clear_bool_vector(i64 %bits, i1 zeroext %clear) {
%flag = zext i1 %clear to i64
%v = call i64 @ml_lp_dp_bits_alloc(i64 %bits, i64 %flag)
ret i64 %v
}
define i64 @make_uninit_bool_vector(i64 %bits) {
%v = call i64 @ml_lp_dp_bits_alloc(i64 %bits, i64 0)
ret i64 %v
}
define i64 @bool_vector_fill(i64 %obj, i64 %init) {
%v = call i64 @ml_lp_dp_bits_fill(i64 %obj, i64 %init)
ret i64 %v
}"))
      (when (= (get d 1) "lp_dp_export_fmake_vector")
        (print "define ptr @allocate_vector_block() {
%block = call ptr @dp_pool_new()
ret ptr %block
}
define void @setup_on_free_list(ptr %p, i64 %bytes) {
call void @dp_pool_publish(ptr %p, i64 %bytes)
ret void
}
define ptr @allocate_vector(i64 %n) {
%obj = call i64 @ml_lp_dp_vec_storage(i64 %n, i64 0)
%raw = sub i64 %obj, 5
%ptr = inttoptr i64 %raw to ptr
ret ptr %ptr
}
define ptr @allocate_nil_vector(i64 %n) {
%obj = call i64 @ml_lp_dp_vec_storage(i64 %n, i64 1)
%raw = sub i64 %obj, 5
%ptr = inttoptr i64 %raw to ptr
ret ptr %ptr
}
define i64 @make_vector(i64 %n, i64 %init) {
%v = call i64 @ml_lp_dp_vec_make(i64 %n, i64 %init)
ret i64 %v
}
define ptr @allocate_pseudovector(i32 %n, i32 %traced, i32 %clear, i32 %kind) {
%words = sext i32 %n to i64
%slots = sext i32 %traced to i64
%zero = sext i32 %clear to i64
%tag = sext i32 %kind to i64
%obj = call i64 @ml_lp_dp_pv_new(i64 %words, i64 %slots, i64 %zero, i64 %tag)
%addr = sub i64 %obj, 5
%p = inttoptr i64 %addr to ptr
ret ptr %p
}"))
      (when (= (get d 1) "lp_dp_export_fmake_marker")
        (print "define i64 @build_marker(ptr %buffer, i64 %pos, i64 %byte) {
%addr = ptrtoint ptr %buffer to i64
%obj = add i64 %addr, 5
%marker = call i64 @ml_lp_dp_mk_build(i64 %obj, i64 %pos, i64 %byte)
ret i64 %marker
}"))
      (when (= (get d 1) "lp_dp_export_fset_marker")
        (print "define i64 @set_marker_restricted(i64 %marker, i64 %position, i64 %buffer) {
%m = call i64 @ml_lp_dp_mk_move(i64 %marker, i64 %position, i64 %buffer, i64 1)
ret i64 %m
}
define i64 @set_marker_both(i64 %marker, i64 %buffer, i64 %pos, i64 %byte) {
%m = call i64 @ml_lp_dp_mk_both(i64 %marker, i64 %buffer, i64 %pos, i64 %byte, i64 0)
ret i64 %m
}
define i64 @set_marker_restricted_both(i64 %marker, i64 %buffer, i64 %pos, i64 %byte) {
%m = call i64 @ml_lp_dp_mk_both(i64 %marker, i64 %buffer, i64 %pos, i64 %byte, i64 1)
ret i64 %m
}
define void @detach_marker(i64 %marker) {
%m = call i64 @ml_lp_dp_mk_detach(i64 %marker)
ret void
}
define void @unchain_marker(ptr %p) {
%addr = ptrtoint ptr %p to i64
%obj = add i64 %addr, 5
%m = call i64 @ml_lp_dp_mk_detach(i64 %obj)
ret void
}
define i64 @marker_position(i64 %marker) {
%pos = call i64 @ml_lp_dp_mk_coord(i64 %marker, i64 0)
ret i64 %pos
}
define i64 @marker_byte_position(i64 %marker) {
%pos = call i64 @ml_lp_dp_mk_coord(i64 %marker, i64 1)
ret i64 %pos
}"))
      (when (= (get d 1) "lp_dp_export_fchar_table_range")
        (print "define i64 @char_table_ref_and_range(i64 %table, i32 %code, ptr %from, ptr %to) {
%value = call i64 @dp_ct_bounds(i64 %table, i32 %code, ptr %from, ptr %to)
ret i64 %value
}"))
      (when (= (get d 1) "lp_dp_export_fmap_char_table")
        (print "define void @map_char_table(ptr %callback, i64 %function, i64 %table, i64 %arg) {
%ignored = call i64 @dp_ct_foreign(ptr %callback, i64 %function, i64 %table, i64 %arg)
ret void
}"))
      (when (= (get d 1) "lp_dp_copy_char_table")
        (print "define i64 @copy_char_table(i64 %table) {
%val = call i64 @ml_lp_dp_copy_char_table(i64 %table)
ret i64 %val
}"))
      (when (= (get d 1) "lp_dp_char_table_ascii")
        (print "define i64 @char_table_ascii(i64 %table) {
%val = call i64 @ml_lp_dp_char_table_ascii(i64 %table)
ret i64 %val
}"))
      (when (= (get d 1) "lp_dp_char_table_set")
        (print "define void @char_table_set(i64 %table, i32 %c, i64 %value) {
%i = sext i32 %c to i64
%stored = call i64 @ml_lp_dp_char_table_set(i64 %table, i64 %i, i64 %value)
ret void
}"))
      (when (= (get d 1) "lp_dp_char_table_set_range")
        (print "define void @char_table_set_range(i64 %table, i32 %lo, i32 %hi, i64 %value) {
%a = sext i32 %lo to i64
%b = sext i32 %hi to i64
%stored = call i64 @ml_lp_dp_char_table_set_range(i64 %table, i64 %a, i64 %b, i64 %value)
ret void
}"))
      ; Fuse the ASCII, no-range arm of lp_dp_ct_find at the ABI boundary.
      ; Check the root once. Inline dp_base and the leaf shape/origin checks,
      ; and follow a bounded chain of missing ASCII entries. Restart the
      ; full walk at the original root on invalid data, cycles or long chains.
      (when (= (get d 1) "lp_dp_char_table_ref")
        (print "define i64 @char_table_ref(i64 %start, i32 %c) {
startLookup:
%index = sext i32 %c to i64
%ascii = icmp ult i64 %index, 128
br i1 %ascii, label %probe, label %slow
probe:
%table = phi i64 [ %start, %startLookup ], [ %parent, %next ]
%left = phi i64 [ 8, %startLookup ], [ %budget, %next ]
%tabletag = and i64 %table, 7
%istable = icmp eq i64 %tabletag, 5
%present = icmp ugt i64 %table, 7
%tagged = and i1 %istable, %present
br i1 %tagged, label %root, label %slow
root:
%address = sub i64 %table, 5
%base = inttoptr i64 %address to ptr
%header = load i64, ptr %base, align 8
%kind = and i64 %header, 4611686019484352512
%typed = icmp eq i64 %kind, 4611686018964258816
%size = and i64 %header, 4095
%large = icmp uge i64 %size, 68
%valid = and i1 %typed, %large
br i1 %valid, label %cache, label %slow
cache:
%slot = getelementptr i64, ptr %base, i64 4
%entry = load i64, ptr %slot, align 8
%tag = and i64 %entry, 7
%vector = icmp eq i64 %tag, 5
br i1 %vector, label %shape, label %uniform
shape:
%real = icmp ugt i64 %entry, 7
br i1 %real, label %subtable, label %slow
subtable:
%raw = sub i64 %entry, 5
%sub = inttoptr i64 %raw to ptr
%h = load i64, ptr %sub, align 8
%k = and i64 %h, 4611686019484352512
%leaf = icmp eq i64 %k, 4611686018981036032
br i1 %leaf, label %lookup, label %uniform
lookup:
%length = and i64 %h, 4095
%wide = icmp eq i64 %length, 129
br i1 %wide, label %origin, label %slow
origin:
%info = getelementptr i64, ptr %sub, i64 1
%depth = load i64, ptr %info, align 8
%zero = icmp eq i64 %depth, 3
br i1 %zero, label %access, label %slow
access:
%offset = add i64 %index, 2
%cell = getelementptr i64, ptr %sub, i64 %offset
%value = load i64, ptr %cell, align 8
%bits = and i64 %value, 7
%complex = icmp eq i64 %bits, 5
%missing = icmp eq i64 %value, 0
br i1 %complex, label %vectorleaf, label %scalar
vectorleaf:
%live = icmp ugt i64 %value, 7
br i1 %live, label %classify, label %slow
classify:
%untagged = sub i64 %value, 5
%object = inttoptr i64 %untagged to ptr
%objectHeader = load i64, ptr %object, align 8
%typecode = and i64 %objectHeader, 4611686019484352512
%nested = icmp eq i64 %typecode, 4611686018981036032
br i1 %nested, label %slow, label %found
scalar:
br i1 %missing, label %default, label %found
found:
ret i64 %value
uniform:
%empty = icmp eq i64 %entry, 0
br i1 %empty, label %default, label %constant
constant:
ret i64 %entry
default:
%defslot = getelementptr i64, ptr %base, i64 1
%def = load i64, ptr %defslot, align 8
%parentSlot = getelementptr i64, ptr %base, i64 2
%parent = load i64, ptr %parentSlot, align 8
%inherit = icmp ne i64 %parent, 0
%unset = icmp eq i64 %def, 0
%walk = and i1 %unset, %inherit
br i1 %walk, label %next, label %resolved
next:
%budget = sub i64 %left, 1
%more = icmp ne i64 %budget, 0
br i1 %more, label %probe, label %slow
resolved:
ret i64 %def
slow:
%fallback = call i64 @ml_lp_dp_char_table_ref(i64 %start, i64 %index)
ret i64 %fallback
}"))
      (when (= (get d 1) "lp_dp_uniprop_table_uncompress")
        (let ((name (get d 1)))
          (print (cat4 "define i64 @" (slice name 6 (bytes name))
                    "(i64 %table, i32 %c) {\n%index = sext i32 %c to i64\n%value = call i64 @ml_"
                    (cat name "(i64 %table, i64 %index)\nret i64 %value\n}")))))
      (when (= (get d 1) "lp_dp_make_sub_char_table")
        (print "define i64 @make_sub_char_table(i32 %depth, i32 %base, i64 %init) {
%d = sext i32 %depth to i64
%b = sext i32 %base to i64
%v = call i64 @ml_lp_dp_make_sub_char_table(i64 %d, i64 %b, i64 %init)
ret i64 %v
}"))
      (when (= (get d 1) "lp_dp_init_casetab")
        (print "define void @lp_init_casetab(i64 %down) {
%table = call i64 @ml_lp_dp_init_casetab(i64 %down)
ret void
}"))
      (when (= (get d 1) "lp_dp_string_cmp")
        (print "define i32 @string_cmp(i64 %x, i64 %y) {
%order = call i64 @ml_lp_dp_string_cmp(i64 %x, i64 %y)
%cmp = trunc i64 %order to i32
ret i32 %cmp
}"))
      (when (= (get d 1) "lp_dp_substring_both")
        (print "define i64 @substring_both(i64 %seq, i64 %lo, i64 %start, i64 %hi, i64 %end) {
%result = call i64 @ml_lp_dp_substring_both(i64 %seq, i64 %lo, i64 %start, i64 %hi, i64 %end)
ret i64 %result
}"))
      (when (= (get d 1) "lp_dp_list_length")
        (print "define i64 @list_length(i64 %list) {
%result = call i64 @ml_lp_dp_list_length(i64 %list)
ret i64 %result
}"))
      (when (begins (get d 1) "lp_dp_export_") (dp-export d))))
    ; The caller supplies two writable ptrdiff_t slots. Publish neither
    ; result until both type checks and the complete range check succeed.
    (when (found (lookup ops "lp_dp_subarray_start"))
      (print "define void @validate_subarray(i64 %seq, i64 %from, i64 %to, i64 %size, ptr %first, ptr %last) {
%lo = call i64 @ml_lp_dp_subarray_start(i64 %from, i64 %size)
%hi = call i64 @ml_lp_dp_validate_subarray(i64 %seq, i64 %from, i64 %to, i64 %size, i64 %lo)
%a = icmp eq ptr %first, null
%b = icmp eq ptr %last, null
%bad = or i1 %a, %b
br i1 %bad, label %invalid, label %publish
invalid:
call void @abort()
unreachable
publish:
store i64 %lo, ptr %first, align 1
store i64 %hi, ptr %last, align 1
ret void
}"))
    (unless (found (lookup ops "lp_dp_export_flist")) (print "declare i64 @Flist(i64, ptr)"))
    (unless (found (lookup ops "lp_dp_export_fcons")) (print "declare i64 @Fcons(i64, i64)"))
    (unless (found (lookup ops "lp_dp_export_fmake_bool_vector"))
      (print "declare i64 @make_uninit_bool_vector(i64)"))
    (unless (found (lookup ops "lp_dp_export_fmake_vector"))
      (print "declare ptr @allocate_vector(i64)
declare ptr @allocate_nil_vector(i64)
declare i64 @make_vector(i64, i64)"))
    (unless (found (lookup ops "lp_dp_export_fvector"))
      (print "declare i64 @Fvector(i64, ptr)"))
    (unless (found (lookup ops "lp_dp_export_frecord"))
      (print "declare i64 @Frecord(i64, ptr)"))
    (unless (found (lookup ops "lp_dp_export_fmarker_position"))
      (print "declare i64 @Fmarker_position(i64)"))
    (unless (found (lookup ops "lp_dp_export_fget_buffer"))
      (print "declare i64 @Fget_buffer(i64)"))
    (unless (found (lookup ops "lp_dp_char_table_ref"))
      (print "declare i64 @char_table_ref(i64, i32)"))
    ; Older kits still provide this symbol in their host unit.
    (unless (found (lookup ops "lp_dp_string_char_to_byte"))
      (print "declare i64 @string_char_to_byte(i64, i64)"))))
