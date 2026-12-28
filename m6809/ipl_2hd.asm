********************************************************************
* FM-11 CP/M-80 2HD IPL
*
* FM-11 ROM IPL loads T0/H0/S1-S4.  The 2HD boot track is the
* standard IBM-style special track: T0/H0 has 26 x 128-byte sectors.
* The IPL loads a 6 KiB resident 6809 I/O-server slot from the rest of
* T0/H0 plus the start of T0/H1:
*
*   T0/H0/S5-S26 : 22 x 128 = $0B00
*   T0/H1/S1-S13 : 13 x 256 = $0D00
*   total                    = $1800
*
* The image is loaded into private physical RAM $10000-$117FF, then the
* IPL establishes the 8 KiB logical resident window at $D000-$EFFF and
* enters the I/O server with A=logical boot drive (4..7).
********************************************************************

                    include   "fm11.inc"


                    org       $0400

STAGE1_STACK        equ       $2000
IOSERVER_DMA_ADDR   equ       $0000      * physical $10000, bank=1
IOSERVER_DMA_BANK   equ       $01
IOSERVER_H0_SECTORS equ       22
IOSERVER_H1_SECTORS equ       13
IOSERVER_FIRSTSEC   equ       5
BOOT_SECTOR_SIZE    equ       128
NORMAL_SECTOR_SIZE  equ       256

MBOX_LEN            equ       10
IOSERVER_BASE       equ       $D000

start               bra       main
                    fcb       0,0,0,0,0,0,0,0,0,0,0

main                orcc      #$50
                    lds       #STAGE1_STACK
        lda     #1
        sta     >$FD39
        lda     #$80
        sta     >$FD38
        clr     >$FD39
        lda     #1
        sta     >$FD38

* Explicitly home the boot drive before loading cylinder zero.
                    lda       >$FD23
                    coma
                    anda      #3
                    sta       >STDFDC_DRIVE
                    clr       >DMA1_MODE
                    lda       #IOSERVER_DMA_BANK
                    sta       >DMA1_BANK
                    clr       >STDFDC_SIDE
                    lbsr      restore_cylinder_zero
                    lbcs      boot_error
                    lda       #IOSERVER_FIRSTSEC
                    sta       >STDFDC_SECTOR
                    ldx       #IOSERVER_DMA_ADDR
                    ldd       #IOSERVER_H0_SECTORS*128
                    lbsr      read_run
                    lbcs      boot_error
                    lda       #$41           ; head 1, MFM
                    sta       >STDFDC_SIDE
                    lda       #1
                    sta       >STDFDC_SECTOR
                    ldx       #IOSERVER_H0_SECTORS*128
                    ldd       #IOSERVER_H1_SECTORS*256
                    lbsr      read_run
                    lbcs      boot_error

load_done
                    clr       >DMA1_MODE
                    clr       >DMA1_BANK

* Ensure the mailbox starts idle before the I/O server takes ownership.
                    ldx       #MBOX_BASE
                    ldu       #MBOX_LEN
                    clra
clear_mailbox       sta       ,x+
                    leau      -1,u
                    cmpu      #0
                    bne       clear_mailbox

* Build task-0 identity mapping while translation is disabled and reserve
* two consecutive logical pages for the resident I/O server.
                    lda       >MMR_CTRL
                    anda      #$7F
                    sta       >MMR_CTRL
                    clr       >MMR_TASK

                    ldx       #MMR_BASE
                    clra
init_mmr            sta       ,x+
                    inca
                    cmpa      #16
                    blo       init_mmr

                    lda       #IOSERVER_PAGE_D
                    sta       >MMR_PAGE_D
                    lda       #IOSERVER_PAGE_E
                    sta       >MMR_PAGE_E

                    lda       >MMR_CTRL
                    ora       #MMR_ENABLE
                    sta       >MMR_CTRL

* A is the logical boot drive E:..H: (4..7).
                    lda       >$FD23
                    coma
                    anda      #3
                    ora       #4
                    jmp       IOSERVER_BASE

* D=byte count, X=bank-relative destination. Stay on the selected side.
read_run            pshs      d,x
                    ldd       #256
                    cmpx      #IOSERVER_H0_SECTORS*128
                    bhs       read_size_ready
                    ldd       #128
read_size_ready
                    lbsr      read_sector
                    puls      d,x
                    bcs       read_run_done
                    cmpx      #IOSERVER_H0_SECTORS*128
                    bhs       read_advance256
                    leax      128,x
                    subd      #128
                    bra       read_advance_done
read_advance256
                    leax      256,x
                    subd      #256
read_advance_done
                    beq       read_run_done
                    inc       >STDFDC_SECTOR
                    bra       read_run
read_run_done       rts
read_sector
                    clr       >DMA1_MODE
                    stx       >DMA1_ADDR_H
                    std       >DMA1_COUNT_H
                    lda       #DMA_READ_MODE
                    sta       >DMA1_MODE
                    lda       #$80
                    sta       >STDFDC_STATUS
                    lbsr      DiskTimerStart
dma_wait            lda       >DMA1_MODE
                    bita      #DMA_COMPLETE
                    bne       dma_done
                    lda       >STDFDC_STATUS
                    bita      #FDC_READERR
                    bne       dma_fail
                    lbsr      DiskTimerPending
                    beq       dma_wait
dma_fail            clr       >DMA1_MODE
                    lda       #$D0
                    sta       >STDFDC_STATUS
                    orcc      #1
                    rts
* Reading HD6844 mode acknowledges DE. Once seen, never poll it again.
dma_done            lda       >DMA1_COUNT_H
                    ora       >DMA1_COUNT_L
                    bne       dma_fail
fdc_finish          lda       >STDFDC_STATUS
                    bita      #FDC_READERR
                    bne       dma_fail
                    bita      #1
                    beq       fdc_idle
                    lbsr      DiskTimerPending
                    beq       fdc_finish
                    bra       dma_fail
fdc_idle
                    clr       >DMA1_MODE
                    andcc     #$FE
                    rts

* DMA is disabled while a Type I command positions the physical head.
restore_cylinder_zero
                    lda       >STDFDC_IRQ
                    lda       #$0B
                    sta       >STDFDC_STATUS
                    lbsr      DiskTimerStart
restore_wait        lda       >STDFDC_STATUS
                    bita      #$01
                    beq       restore_done
                    lbsr      DiskTimerPending
                    beq       restore_wait
                    bra       restore_fail
restore_done        bita      #$90
                    bne       restore_fail
                    lda       >STDFDC_TRACK
                    bne       restore_fail
                    lda       >STDFDC_IRQ
                    andcc     #$FE
                    rts
restore_fail        lda       >STDFDC_IRQ
                    orcc      #$01
                    rts

boot_error          bra       boot_error

* PTM timer 3: 19200 Hz / 8, continuous, no IRQ.
* Latch 35999 = 15 s. Explicitly acknowledge stale timeout; status bit 2 is sticky.
DiskTimerStart
        pshs    cc,d
        orcc    #$50
        ldd     #35999
        std     >$FD3E
        lda     >$FD39          * acknowledge any stale T3 timeout
        lda     >$FD3E          * status then counter MSB clears flag
        puls    cc,d,pc
DiskTimerPending
        pshs    a
        lda     >$FD39
        bita    #4
        puls    a,pc
                    end       start
