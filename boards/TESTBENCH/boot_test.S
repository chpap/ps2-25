#
# Boot sector of the diskette that bios_tb.sv puts in drive A. It tries INT 13h: the type and
# size of the drive, a whole track, a write and the read of it. It shows what it finds.
#
        .code16
        .arch   i286
        .intel_syntax noprefix
        .text

        .equ    BUFFER, 0x8000

start:  xor     ax, ax
        mov     ds, ax
        mov     ss, ax
        mov     sp, 0x7C00
        push    cs
        pop     es
        sti
        mov     [0x7C00 + drive], dl
        mov     si, 0x7C00 + hello
        call    print

        mov     ah, 0x15                # type: 2 = with a change line
        mov     dl, [0x7C00 + drive]
        int     0x13
        jc      fail
        mov     al, ah
        call    digits
        mov     ah, 0x08                # tracks and sectors: 4F and 12
        mov     dl, [0x7C00 + drive]
        int     0x13
        jc      fail
        push    cx
        mov     al, ch
        call    digits
        pop     ax
        call    digits

        # The last track holds the sector numbers
        xor     ax, ax
        mov     es, ax
        mov     ax, 0x0212              # 18 sectors
        mov     bx, BUFFER
        mov     cx, 0x4F01
        mov     dh, 1
        mov     dl, [0x7C00 + drive]
        int     0x13
        jc      fail
        mov     si, BUFFER
        mov     bl, 1
1:      mov     cx, 512
2:      lodsb
        cmp     al, bl
        jne     wrong
        loop    2b
        inc     bl
        cmp     bl, 19
        jb      1b

        # A write, and the read of it somewhere else
        mov     di, BUFFER
        mov     cx, 512
1:      mov     al, cl
        xor     al, ch
        stosb
        loop    1b
        mov     ax, 0x0301
        call    sector
        mov     ax, 0x0201
        mov     bx, BUFFER + 0x1000
        call    sector2
        mov     si, BUFFER
        mov     di, BUFFER + 0x1000
        mov     cx, 256
        repe    cmpsw
        jne     wrong
        mov     si, 0x7C00 + good
        call    print
stop:   hlt
        jmp     stop

wrong:  mov     ah, 0xEE
fail:   mov     al, ah
        call    digits
        mov     si, 0x7C00 + bad
        call    print
        jmp     stop

sector: mov     bx, BUFFER
sector2:
        mov     cx, 0x2805              # track 40, sector 5, side 0
        mov     dh, 0
        mov     dl, [0x7C00 + drive]
        int     0x13
        jc      fail
        ret

print:  lodsb
        test    al, al
        jz      1f
        call    letter
        jmp     print
1:      ret

digits: push    ax
        shr     al, 4
        call    1f
        pop     ax
        push    ax
        call    1f
        mov     al, 0x20
        call    letter
        pop     ax
        ret
1:      and     al, 0x0F
        add     al, 0x90
        daa
        adc     al, 0x40
        daa
letter: push    bx
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        pop     bx
        ret

hello:  .asciz  "\r\nBooted from the diskette. "
good:   .asciz  "INT 13h works.\r\n"
bad:    .asciz  "INT 13h FAILED.\r\n"
drive:  .byte   0

        .org    510
        .byte   0x55, 0xAA

        # Track 79, side 1
        .org    (79*36 + 18) * 512
        .set    n, 1
        .rept   18
        .fill   512, 1, n
        .set    n, n + 1
        .endr
