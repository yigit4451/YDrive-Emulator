#ifndef YD_CORE_MD_CD_H
#define YD_CORE_MD_CD_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ==========================================================================
 * SEGA CD / Mega-CD Hardware Memory & Gate Array Constants (Phase 1)
 *
 * Main-CPU (Genesis M68K) Expansion Map when SEGA CD is attached:
 * 0x000000 - 0x01FFFF : 128 KB Main-CPU Boot BIOS ROM (0x000072 = H-INT Vec)
 * 0x020000 - 0x03FFFF : 128 KB Banked Window into 512 KB Sub-CPU PRG-RAM
 * 0x200000 - 0x23FFFF : 256 KB Word RAM (2M Mode, or 128 KB Bank + Cell Image in 1M Mode)
 * 0xA12000 - 0xA1202F : Gate Array Control, Memory Mode & Communication Registers
 * ========================================================================== */
#define YD_MCD_BIOS_SIZE        0x020000u  /* 128 KB Main-CPU BIOS ROM           */
#define YD_MCD_PRG_RAM_SIZE     0x080000u  /* 512 KB Sub-CPU Program RAM         */
#define YD_MCD_WORD_RAM_SIZE    0x040000u  /* 256 KB Shared Word RAM (2M / 1M)   */
#define YD_MCD_BRAM_SIZE        0x002000u  /* 8 KB Internal Backup RAM           */

/* Gate Array Memory Mode Bits (0xA12003) */
#define YD_MCD_MEM_RET          (1u << 0)  /* Return Word RAM to Main-CPU / Bank */
#define YD_MCD_MEM_DMNA         (1u << 1)  /* Main-CPU requests Word RAM return  */
#define YD_MCD_MEM_MODE_1M      (1u << 2)  /* 0 = 2M Mode (256KB), 1 = 1M Mode   */

/* Sub-CPU Control Bits (0xA12000 - 0xA12001) */
#define YD_MCD_CTRL_IFL2        (1u << 0)  /* 0xA12000 Bit 0: Trigger Sub INT2   */
#define YD_MCD_CTRL_IEN2        (1u << 7)  /* 0xA12000 Bit 7: Sub INT2 Enabled   */
#define YD_MCD_CTRL_SRES        (1u << 0)  /* 0xA12001 Bit 0: 1=Run, 0=Reset     */
#define YD_MCD_CTRL_SBRQ        (1u << 1)  /* 0xA12001 Bit 1: 1=BusReq / BusAck  */

/* Detected SEGA CD / Mega-CD BIOS & Disc Region */
typedef enum yd_mcd_region {
    YD_MCD_REGION_UNKNOWN = 0,
    YD_MCD_REGION_US      = 1, /* North America (Sega CD NTSC-U) */
    YD_MCD_REGION_EU      = 2, /* Europe (Mega-CD PAL-E)         */
    YD_MCD_REGION_JP      = 3  /* Japan (Mega-CD NTSC-J)         */
} yd_mcd_region_t;

/* ==========================================================================
 * SEGA CD / Mega-CD Subsystem State Structure (`yd_md_cd_t`)
 * ========================================================================== */
typedef struct yd_md_cd {
    /* Core Memory Buffers (Dynamically allocated on init/load to keep struct compact) */
    uint8_t        *bios_rom;                       /* 128 KB Main-CPU BIOS ROM   */
    uint8_t        *prg_ram;                        /* 512 KB Sub-CPU PRG-RAM     */
    uint8_t        *word_ram;                       /* 256 KB Word RAM (2M / 1M)  */
    uint8_t         bram[YD_MCD_BRAM_SIZE];         /* 8 KB Internal Backup RAM   */

    bool            bios_loaded;
    bool            disc_loaded;
    yd_mcd_region_t region;
    char            disc_path[1024];

    /* Gate Array Register 0xA12000 - 0xA12001: Sub-CPU Reset, BusReq & INT2 */
    bool            sub_reset_released;             /* SRES: true = running, false = reset */
    bool            sub_busreq;                     /* SBRQ: true = Main-CPU holds Sub bus */
    bool            sub_int2_pending;               /* IFL2: INT2 asserted to Sub-CPU      */
    bool            sub_int2_enabled;               /* IEN2: Sub-CPU allows INT2           */
    uint8_t         led_state;                      /* Ready / Access LED status bits      */

    /* Gate Array Register 0xA12002 - 0xA12003: PRG-RAM Bank, Write-Protect & Word RAM Mode */
    uint8_t         prg_wp_mask;                    /* 0xA12002: Write-protect 2KB blocks  */
    uint8_t         prg_bank;                       /* 0xA12003 bits 7..6: 128KB bank 0..3 */
    bool            word_ram_1m_mode;               /* MODE: false = 2M, true = 1M         */
    bool            word_ram_dmna;                  /* DMNA: Main->Sub Word RAM handoff    */
    bool            word_ram_ret;                   /* RET:  Sub->Main Word RAM / 1M bank  */

    /* Gate Array Register 0xA12004 - 0xA1200D: CDC, H-INT Vector & Stopwatch */
    uint16_t        cdc_mode;                       /* 0xA12004 */
    uint16_t        hint_vector;                    /* 0xA12006 (Mapped at Main 0x000072)  */
    uint16_t        cdc_host_data;                  /* 0xA12008 */
    uint16_t        cdc_dma_addr;                   /* 0xA1200A */
    uint16_t        stopwatch;                      /* 0xA1200C (12-bit counter)           */
    uint32_t        stopwatch_cycle_accum;

    /* Gate Array Register 0xA1200E - 0xA1202F: Main <-> Sub Communication */
    uint8_t         comm_flag_main;                 /* 0xA1200E (CFM: Main-CPU R/W)        */
    uint8_t         comm_flag_sub;                  /* 0xA1200F (CFS: Sub-CPU R/W)         */
    uint16_t        comm_cmd[8];                    /* 0xA12010 - 0xA1201F (COMM0..COMM7)  */
    uint16_t        comm_status[8];                 /* 0xA12020 - 0xA1202F (STAT0..STAT7)  */
} yd_md_cd_t;

/* ==========================================================================
 * SEGA CD / Mega-CD Public API
 * ========================================================================== */

void            yd_md_cd_init(yd_md_cd_t *cd);
void            yd_md_cd_destroy(yd_md_cd_t *cd);
void            yd_md_cd_reset(yd_md_cd_t *cd);

/**
 * Inspect a 128 KB / 256 KB SEGA CD BIOS or disc header to determine its region
 * (`YD_MCD_REGION_US`, `YD_MCD_REGION_EU`, or `YD_MCD_REGION_JP`).
 */
yd_mcd_region_t yd_md_cd_detect_bios_region(const uint8_t *data, size_t size);

/**
 * Load a SEGA CD / Mega-CD Main-CPU BIOS image (128 KB or 256 KB) into `cd->bios_rom`
 * and configure the hardware region.
 */
bool            yd_md_cd_load_bios(yd_md_cd_t *cd, const uint8_t *bios_data, size_t bios_size);

/**
 * Attach a SEGA CD disc image path (`.cue` or `.iso`) and optional sector 0 header
 * for region detection.
 */
bool            yd_md_cd_attach_disc(yd_md_cd_t *cd,
                                     const char    *disc_path,
                                     const uint8_t *header_data,
                                     size_t         header_size);

/**
 * Advance the Gate Array 12-bit stopwatch timer and Sub-CPU handshake state
 * by `m68k_cycles` Main-CPU clock cycles.
 */
void            yd_md_cd_step_cycles(yd_md_cd_t *cd, int m68k_cycles);

/* Main-CPU Bus Accessors (0x000000-0x3FFFFF & Gate Array 0xA12000-0xA1202F) */
uint8_t         yd_md_cd_main_read8(void *ctx, uint32_t addr);
uint16_t        yd_md_cd_main_read16(void *ctx, uint32_t addr);
void            yd_md_cd_main_write8(void *ctx, uint32_t addr, uint8_t val);
void            yd_md_cd_main_write16(void *ctx, uint32_t addr, uint16_t val);

uint8_t         yd_md_cd_gate_read8(void *ctx, uint32_t addr);
uint16_t        yd_md_cd_gate_read16(void *ctx, uint32_t addr);
void            yd_md_cd_gate_write8(void *ctx, uint32_t addr, uint8_t val);
void            yd_md_cd_gate_write16(void *ctx, uint32_t addr, uint16_t val);

#ifdef __cplusplus
}
#endif

#endif /* YD_CORE_MD_CD_H */
