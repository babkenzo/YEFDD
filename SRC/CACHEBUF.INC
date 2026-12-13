; Keep the guarded track payload after all resident executable code.
align 2
cache_guard_before: times 16 db 0a5h
cache_buffer: times 18*512 db 0
cache_guard_after: times 16 db 0a5h
