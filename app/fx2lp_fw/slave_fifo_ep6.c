//==============================================================================
// File   : slave_fifo_ep6.c
// Target : Cypress CY7C68013A-56PVXC (EZ-USB FX2LP, U2 on K01 Board)
// Tool   : SDCC (mcs51)
//
// Purpose:
//   Minimal, self-contained 8051 firmware for ChosenSample Mode 3.
//   Leaves USBCS.RENUM = 0 so the silicon default USB device (VID=0x04B4,
//   PID=0x8613, AltIntfc 1 -> EP6 Bulk IN 0x86) remains bound to CyUSB without
//   re-enumeration, and configures Synchronous 16-bit Slave FIFO on EP6 IN:
//     - CPUCS      = 0x02 : 12 MHz CPU & CLKOUT -> drives USB_CLKO (FPGA Pin 24)
//     - IFCONFIG   = 0xA3 : Internal 30 MHz IFCLK output -> USB_IFCLK (Pin 25),
//                           Synchronous Slave FIFO mode
//     - PORTACFG   = 0x00 : PA7 = SLCS# (active-low)
//     - FIFOPINPOLAR=0x00 : Active-low SLCS#, SLWR#, SLRD#, SLOE#, PKTEND#, FLAGA
//     - PINFLAGSAB = 0x0E : FLAGA (USB_CTL0) = EP6 Full Flag (active-low:
//                           HIGH when EP6 is NOT full, LOW when full)
//     - EP6CFG     = 0xE0 : Valid, IN, Bulk, 512-byte, Quad-buffered
//     - EP6FIFOCFG = 0x0D : AUTOIN=1, ZEROLENIN=1, WORDWIDE=1 (16-bit FD[15:0])
//     - EP6AUTOINLEN      : 512 bytes (High-Speed) or 64 bytes (Full-Speed)
//==============================================================================

#include <stdint.h>

// FX2LP XDATA Memory-Mapped Registers (verified against Cypress fx2regs.h)
__xdata __at(0xE600) volatile uint8_t CPUCS;
__xdata __at(0xE601) volatile uint8_t IFCONFIG;
__xdata __at(0xE602) volatile uint8_t PINFLAGSAB;
__xdata __at(0xE603) volatile uint8_t PINFLAGSCD;
__xdata __at(0xE604) volatile uint8_t FIFORESET;
__xdata __at(0xE609) volatile uint8_t FIFOPINPOLAR;
__xdata __at(0xE60B) volatile uint8_t REVCTL;
__xdata __at(0xE612) volatile uint8_t EP2CFG;
__xdata __at(0xE613) volatile uint8_t EP4CFG;
__xdata __at(0xE614) volatile uint8_t EP6CFG;
__xdata __at(0xE615) volatile uint8_t EP8CFG;
__xdata __at(0xE61A) volatile uint8_t EP6FIFOCFG;
__xdata __at(0xE624) volatile uint8_t EP6AUTOINLENH;
__xdata __at(0xE625) volatile uint8_t EP6AUTOINLENL;
__xdata __at(0xE670) volatile uint8_t PORTACFG;
__xdata __at(0xE680) volatile uint8_t USBCS;

#define SYNCDELAY() do { \
    __asm nop __endasm;  \
    __asm nop __endasm;  \
    __asm nop __endasm;  \
    __asm nop __endasm;  \
    __asm nop __endasm;  \
    __asm nop __endasm;  \
} while (0)

static void update_autoin_len(uint8_t is_high_speed)
{
    if (is_high_speed) {
        // High-Speed USB 2.0: 512-byte packets (256 x 16-bit ADC words)
        EP6AUTOINLENH = 0x02;
        SYNCDELAY();
        EP6AUTOINLENL = 0x00;
        SYNCDELAY();
    } else {
        // Full-Speed USB 1.1 fallback: 64-byte packets (32 x 16-bit ADC words)
        EP6AUTOINLENH = 0x00;
        SYNCDELAY();
        EP6AUTOINLENL = 0x40;
        SYNCDELAY();
    }
}

static void init_slave_fifo(void)
{
    // 12 MHz CPU & CLKOUT enabled -> matches ChosenSample 12 MHz USB_CLKO design
    CPUCS = 0x02;
    SYNCDELAY();

    // Recommended by Cypress TRM before configuring Slave FIFOs
    REVCTL = 0x03;
    SYNCDELAY();

    // Internal 30 MHz IFCLK driven out on IFCLK pin, Synchronous Slave FIFO
    IFCONFIG = 0xA3;
    SYNCDELAY();

    // PA7 = SLCS# (bmFLAGD = 0)
    PORTACFG = 0x00;
    SYNCDELAY();

    // All Slave FIFO control & flag signals active-low
    FIFOPINPOLAR = 0x00;
    SYNCDELAY();

    // FLAGA (CTL0 -> FPGA Pin 77) = EP6 Full Flag (active-low: 1 = not full)
    PINFLAGSAB = 0x0E;
    SYNCDELAY();
    PINFLAGSCD = 0x00;
    SYNCDELAY();

    // Configure EP6 as Bulk IN, 512-byte, Quad-buffered; disable unused EPs
    EP2CFG = 0x00;
    SYNCDELAY();
    EP4CFG = 0x00;
    SYNCDELAY();
    EP6CFG = 0xE0;
    SYNCDELAY();
    EP8CFG = 0x00;
    SYNCDELAY();

    // Reset EP6 FIFO cleanly
    FIFORESET = 0x80;  // NAK-ALL
    SYNCDELAY();
    FIFORESET = 0x06;  // Reset EP6
    SYNCDELAY();
    FIFORESET = 0x00;  // Release NAK-ALL
    SYNCDELAY();

    // 16-bit WORDWIDE Slave FIFO with AUTOIN & ZEROLENIN
    EP6FIFOCFG = 0x0D;
    SYNCDELAY();

    // Set packet auto-commit length according to current USB bus speed
    update_autoin_len((USBCS & 0x80) != 0);
}

void main(void)
{
    uint8_t last_hsm;

    init_slave_fifo();
    last_hsm = (USBCS & 0x80);

    // Keep tracking High-Speed / Full-Speed status in case of USB bus reset
    for (;;) {
        uint8_t cur_hsm = (USBCS & 0x80);
        if (cur_hsm != last_hsm) {
            last_hsm = cur_hsm;
            update_autoin_len(cur_hsm != 0);
        }
    }
}
