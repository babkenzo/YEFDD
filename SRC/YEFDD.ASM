bits 16
cpu 386
org 0
%define YEFDD_SPEED_STATS 1
%include "BLOCK.INC"
%include "HW.INC"
%include "HMABUF.INC"
%include "PROFILE.INC"
%include "FDCMODE.INC"
%include "WRITEBATCH.INC"
%include "STABILITY.INC"
%include "CACHEBUF.INC"
resident_all_end:
