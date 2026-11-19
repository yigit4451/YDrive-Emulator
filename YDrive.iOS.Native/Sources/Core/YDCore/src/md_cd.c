#include "md_cd.h"
#include <stdlib.h>
#include <string.h>

/* ==========================================================================
 * Internal Helpers: String & Region Header Inspection
 * ========================================================================== */

static bool yd_mcd_mem_contains_ci(const uint8_t *buf, size_t buf_len, const char *needle) {
    if (!buf || !needle) {
        return false;
    }
    size_t nlen = strlen(needle);
    if (nlen == 0u || nlen > buf_len) {
        return false;
    }
    for (size_t i = 0; i <= buf_len - nlen; i++) {
        bool match = true;
        for (size_t j = 0; j < nlen; j++) {
            uint8_t c1 = buf[i + j];
            uint8_t c2 = (uint8_t)needle[j];
            if (c1 >= 'a' && c1 <= 'z') c1 = (uint8_t)(c1 - ('a' - 'A'));
            if (c2 >= 'a' && c2 <= 'z') c2 = (uint8_t)(c2 - ('a' - 'A'));
            if (c1 != c2) {
                match = false;
                break;
            }
        }
        if (match) {
            return true;
        }
    }
    return false;
}

static yd_mcd_region_t yd_mcd_parse_sega_header(const uint8_t *hdr, size_t len) {
    if (!hdr || len < 0x200u) {
        return YD_MCD_REGION_UNKNOWN;
    }

    if (!yd_mcd_mem_contains_ci(hdr + 0x100u, 0x20u, "SEGA")) {
        return YD_MCD_REGION_UNKNOWN;
    }

    /* 1. Check standard region character at 0x1F0 */
    uint8_t reg_ch = hdr[0x1F0u];
    if (reg_ch >= 'a' && reg_ch <= 'z') {
        reg_ch = (uint8_t)(reg_ch - ('a' - 'A'));
    }
    if (reg_ch == 'U' || reg_ch == 'A' || reg_ch == '4') {
        return YD_MCD_REGION_US;
    }
    if (reg_ch == 'E' || reg_ch == '8') {
        return YD_MCD_REGION_EU;
    }
    if (reg_ch == 'J' || reg_ch == '1') {
        return YD_MCD_REGION_JP;
    }

    /* 2. Check regional strings in 0x100..0x1FF */
    const uint8_t *info = hdr + 0x100u;
    if (yd_mcd_mem_contains_ci(info, 0x100u, "USA") ||
        yd_mcd_mem_contains_ci(info, 0x100u, "AMERICA") ||
        yd_mcd_mem_contains_ci(info, 0x100u, "NTSC-U") ||
        yd_mcd_mem_contains_ci(info, 0x100u, "SEGA-CD")) {
        return YD_MCD_REGION_US;
    }
    if (yd_mcd_mem_contains_ci(info, 0x100u, "EUROPE") ||
        yd_mcd_mem_contains_ci(info, 0x100u, "PAL")) {
        return YD_MCD_REGION_EU;
    }
    if (yd_mcd_mem_contains_ci(info, 0x100u, "JAPAN") ||
        yd_mcd_mem_contains_ci(info, 0x100u, "NTSC-J")) {
        return YD_MCD_REGION_JP;
    }

    return YD_MCD_REGION_UNKNOWN;
}

/* ==========================================================================
 * Lifecycle & Reset
 * ========================================================================== */

static bool yd_md_cd_ensure_buffers(yd_md_cd_t *cd) {
    if (!cd) {
        return false;
    }
    if (!cd->bios_rom) {
        cd->bios_rom = (uint8_t *)calloc(1u, YD_MCD_BIOS_SIZE);
    }
    if (!cd->prg_ram) {
        cd->prg_ram = (uint8_t *)calloc(1u, YD_MCD_PRG_RAM_SIZE);
    }
    if (!cd->word_ram) {
        cd->word_ram = (uint8_t *)calloc(1u, YD_MCD_WORD_RAM_SIZE);
    }
    return (cd->bios_rom != NULL && cd->prg_ram != NULL && cd->word_ram != NULL);
}

void yd_md_cd_init(yd_md_cd_t *cd) {
    if (!cd) {
        return;
    }
    memset(cd, 0, sizeof(*cd));
    cd->region      = YD_MCD_REGION_US;
    cd->hint_vector = 0xFFFFu;
    yd_md_cd_reset(cd);
}

void yd_md_cd_destroy(yd_md_cd_t *cd) {
    if (!cd) {
        return;
    }
    if (cd->bios_rom) {
        free(cd->bios_rom);
        cd->bios_rom = NULL;
    }
    if (cd->prg_ram) {
        free(cd->prg_ram);
        cd->prg_ram = NULL;
    }
    if (cd->word_ram) {
        free(cd->word_ram);
        cd->word_ram = NULL;
    }
    cd->bios_loaded = false;
    cd->disc_loaded = false;
}

void yd_md_cd_reset(yd_md_cd_t *cd) {
    if (!cd) {
        return;
    }
    if (cd->prg_ram) {
        memset(cd->prg_ram, 0, YD_MCD_PRG_RAM_SIZE);
    }
    if (cd->word_ram) {
        memset(cd->word_ram, 0, YD_MCD_WORD_RAM_SIZE);
    }

    /* Power-on Gate Array defaults:
     * - Sub-CPU held in reset (SRES = 0), BusReq asserted to Main-CPU (SBRQ = 1)
     * - Word RAM in 2M mode assigned to Main-CPU (RET = 1, DMNA = 0, MODE = 0)
     * - H-INT Vector initialized to 0xFFFF
     */
    cd->sub_reset_released    = false;
    cd->sub_busreq            = true;
    cd->sub_int2_pending      = false;
    cd->sub_int2_enabled      = true;
    cd->led_state             = 0x02u; /* Ready LED ON */

    cd->prg_wp_mask           = 0x00u;
    cd->prg_bank              = 0x00u;
    cd->word_ram_1m_mode      = false;
    cd->word_ram_dmna         = false;
    cd->word_ram_ret          = true;

    cd->cdc_mode              = 0x0000u;
    cd->hint_vector           = 0xFFFFu;
    cd->cdc_host_data         = 0x0000u;
    cd->cdc_dma_addr          = 0x0000u;
    cd->stopwatch             = 0x0000u;
    cd->stopwatch_cycle_accum = 0u;

    cd->comm_flag_main        = 0x00u;
    cd->comm_flag_sub         = 0x00u;
    memset(cd->comm_cmd, 0, sizeof(cd->comm_cmd));
    memset(cd->comm_status, 0, sizeof(cd->comm_status));
}

/* ==========================================================================
 * BIOS Loading & Region Detection (US / EU / JP)
 * ========================================================================== */

yd_mcd_region_t yd_md_cd_detect_bios_region(const uint8_t *data, size_t size) {
    if (!data || size < 0x200u) {
        return YD_MCD_REGION_UNKNOWN;
    }

    /* 1. Direct Big-Endian header check at offset 0x000 */
    yd_mcd_region_t reg = yd_mcd_parse_sega_header(data, size);
    if (reg != YD_MCD_REGION_UNKNOWN) {
        return reg;
    }

    /* 2. Check Raw 2352-byte CD-ROM Mode 1 sector header (16-byte sync/header offset) */
    if (size >= 0x210u) {
        reg = yd_mcd_parse_sega_header(data + 0x10u, size - 0x10u);
        if (reg != YD_MCD_REGION_UNKNOWN) {
            return reg;
        }
    }

    /* 3. Check if BIOS image is 16-bit byte-swapped ("ESAG" at 0x100) */
    if (size >= 0x200u && data[0x100] == 'E' && data[0x101] == 'S' &&
        data[0x102] == 'A' && data[0x103] == 'G') {
        uint8_t swapped[0x200];
        for (size_t i = 0; i < 0x200u; i += 2u) {
            swapped[i + 0u] = data[i + 1u];
            swapped[i + 1u] = data[i + 0u];
        }
        reg = yd_mcd_parse_sega_header(swapped, sizeof(swapped));
        if (reg != YD_MCD_REGION_UNKNOWN) {
            return reg;
        }
    }

    return YD_MCD_REGION_UNKNOWN;
}

bool yd_md_cd_load_bios(yd_md_cd_t *cd, const uint8_t *bios_data, size_t bios_size) {
    if (!cd || !bios_data || bios_size < YD_MCD_BIOS_SIZE) {
        return false;
    }
    if (!yd_md_cd_ensure_buffers(cd)) {
        return false;
    }

    bool byte_swapped = (bios_size >= 0x104u &&
                         bios_data[0x100] == 'E' && bios_data[0x101] == 'S' &&
                         bios_data[0x102] == 'A' && bios_data[0x103] == 'G');

    size_t copy_len = (bios_size > YD_MCD_BIOS_SIZE) ? YD_MCD_BIOS_SIZE : bios_size;
    if (byte_swapped) {
        for (size_t i = 0; i + 1u < copy_len; i += 2u) {
            cd->bios_rom[i + 0u] = bios_data[i + 1u];
            cd->bios_rom[i + 1u] = bios_data[i + 0u];
        }
    } else {
        memcpy(cd->bios_rom, bios_data, copy_len);
    }

    yd_mcd_region_t detected = yd_md_cd_detect_bios_region(cd->bios_rom, copy_len);
    if (detected != YD_MCD_REGION_UNKNOWN) {
        cd->region = detected;
    }
    cd->bios_loaded = true;
    return true;
}

bool yd_md_cd_attach_disc(yd_md_cd_t *cd,
                          const char    *disc_path,
                          const uint8_t *header_data,
                          size_t         header_size) {
    if (!cd) {
        return false;
    }
    if (!yd_md_cd_ensure_buffers(cd)) {
        return false;
    }

    if (disc_path) {
        strncpy(cd->disc_path, disc_path, sizeof(cd->disc_path) - 1u);
        cd->disc_path[sizeof(cd->disc_path) - 1u] = '\0';
        cd->disc_loaded = true;
    }

    if (header_data && header_size >= 0x200u) {
        yd_mcd_region_t disc_reg = yd_md_cd_detect_bios_region(header_data, header_size);
        if (disc_reg != YD_MCD_REGION_UNKNOWN) {
            cd->region = disc_reg;
        }
    }
    return true;
}

void yd_md_cd_step_cycles(yd_md_cd_t *cd, int m68k_cycles) {
    if (!cd || m68k_cycles <= 0) {
        return;
    }
    /* Gate Array 12-bit stopwatch ticks every 30.72 us (~236 M68K clocks at 7.67 MHz) */
    cd->stopwatch_cycle_accum += (uint32_t)m68k_cycles;
    while (cd->stopwatch_cycle_accum >= 236u) {
        cd->stopwatch_cycle_accum -= 236u;
        cd->stopwatch = (uint16_t)((cd->stopwatch + 1u) & 0x0FFFu);
    }
}

/* ==========================================================================
 * Main-CPU Memory Window (0x000000 - 0x3FFFFF: BIOS, PRG-RAM & Word RAM)
 * ========================================================================== */

uint8_t yd_md_cd_main_read8(void *ctx, uint32_t addr) {
    yd_md_cd_t *cd = (yd_md_cd_t *)ctx;
    if (!cd) {
        return 0xFFu;
    }
    addr &= 0x3FFFFFu;

    /* 0x000000 - 0x1FFFFF: BIOS ROM (even 128KB blocks) & Banked PRG-RAM (odd 128KB blocks) */
    if (addr < 0x200000u) {
        if ((addr & 0x020000u) == 0u) {
            uint32_t bios_off = addr & 0x01FFFFu;
            /* Hardware Gate Array overrides Level 4 H-INT Vector low word at 0x000072..0x000073 */
            if (bios_off == 0x000072u) {
                return (uint8_t)(cd->hint_vector >> 8);
            }
            if (bios_off == 0x000073u) {
                return (uint8_t)(cd->hint_vector & 0xFFu);
            }
            if (cd->bios_rom && cd->bios_loaded) {
                return cd->bios_rom[bios_off];
            }
            return 0xFFu;
        } else {
            /* 0x020000 - 0x03FFFF: 128 KB Banked Window into 512 KB PRG-RAM */
            if (cd->prg_ram) {
                uint32_t bank_base = ((uint32_t)(cd->prg_bank & 0x03u)) << 17;
                return cd->prg_ram[bank_base | (addr & 0x01FFFFu)];
            }
            return 0xFFu;
        }
    }

    /* 0x200000 - 0x3FFFFF: 256 KB Word RAM (2M Mode or 1M Banked Mode) */
    if (cd->word_ram) {
        if (!cd->word_ram_1m_mode) {
            /* 2M Mode: Full 256 KB mapped linearly at 0x200000 - 0x23FFFF */
            return cd->word_ram[addr & 0x03FFFFu];
        } else {
            /* 1M Mode: 128 KB Bank 0 or Bank 1 based on RET bit */
            uint32_t bank_base = cd->word_ram_ret ? 0x020000u : 0x000000u;
            return cd->word_ram[bank_base | (addr & 0x01FFFFu)];
        }
    }
    return 0xFFu;
}

uint16_t yd_md_cd_main_read16(void *ctx, uint32_t addr) {
    uint8_t hi = yd_md_cd_main_read8(ctx, addr);
    uint8_t lo = yd_md_cd_main_read8(ctx, addr + 1u);
    return (uint16_t)(((uint16_t)hi << 8) | (uint16_t)lo);
}

void yd_md_cd_main_write8(void *ctx, uint32_t addr, uint8_t val) {
    yd_md_cd_t *cd = (yd_md_cd_t *)ctx;
    if (!cd) {
        return;
    }
    addr &= 0x3FFFFFu;

    /* 0x020000 - 0x03FFFF (and mirrors in 0x000000-0x1FFFFF): Banked 128 KB PRG-RAM Window */
    if (addr < 0x200000u) {
        if ((addr & 0x020000u) != 0u && cd->prg_ram) {
            uint32_t bank_base = ((uint32_t)(cd->prg_bank & 0x03u)) << 17;
            uint32_t prg_addr  = bank_base | (addr & 0x01FFFFu);
            /* Write-protect mask `prg_wp_mask` protects up to the first 512 KB in 2 KB blocks */
            uint32_t wp_limit  = ((uint32_t)cd->prg_wp_mask) << 11;
            if (prg_addr >= wp_limit) {
                cd->prg_ram[prg_addr] = val;
            }
        }
        return;
    }

    /* 0x200000 - 0x3FFFFF: 256 KB Word RAM */
    if (cd->word_ram) {
        if (!cd->word_ram_1m_mode) {
            cd->word_ram[addr & 0x03FFFFu] = val;
        } else {
            uint32_t bank_base = cd->word_ram_ret ? 0x020000u : 0x000000u;
            cd->word_ram[bank_base | (addr & 0x01FFFFu)] = val;
        }
    }
}

void yd_md_cd_main_write16(void *ctx, uint32_t addr, uint16_t val) {
    yd_md_cd_main_write8(ctx, addr, (uint8_t)(val >> 8));
    yd_md_cd_main_write8(ctx, addr + 1u, (uint8_t)(val & 0xFFu));
}

/* ==========================================================================
 * Gate Array Registers (0xA12000 - 0xA1202F)
 * ========================================================================== */

uint8_t yd_md_cd_gate_read8(void *ctx, uint32_t addr) {
    yd_md_cd_t *cd = (yd_md_cd_t *)ctx;
    if (!cd) {
        return 0x00u;
    }
    uint32_t off = addr & 0x3Fu;

    switch (off) {
        case 0x00u: {
            /* 0xA12000 (High byte): Bit 7 = IEN2, Bit 0 = IFL2 */
            uint8_t v = 0u;
            if (cd->sub_int2_enabled) v |= YD_MCD_CTRL_IEN2;
            if (cd->sub_int2_pending) v |= YD_MCD_CTRL_IFL2;
            return v;
        }
        case 0x01u: {
            /* 0xA12001 (Low byte): Bit 1 = SBRQ/SACK, Bit 0 = SRES */
            uint8_t v = 0u;
            if (cd->sub_reset_released)              v |= YD_MCD_CTRL_SRES;
            if (cd->sub_busreq || !cd->sub_reset_released) v |= YD_MCD_CTRL_SBRQ;
            return v;
        }
        case 0x02u:
            /* 0xA12002 (High byte): PRG-RAM Write-Protect Mask */
            return cd->prg_wp_mask;
        case 0x03u: {
            /* 0xA12003 (Low byte): Bits 7..6 = PRG Bank, Bit 2 = MODE, Bit 1 = DMNA, Bit 0 = RET */
            uint8_t v = (uint8_t)((cd->prg_bank & 0x03u) << 6);
            if (cd->word_ram_1m_mode) v |= YD_MCD_MEM_MODE_1M;
            if (cd->word_ram_dmna)    v |= YD_MCD_MEM_DMNA;
            if (cd->word_ram_ret)     v |= YD_MCD_MEM_RET;
            return v;
        }
        case 0x04u: return (uint8_t)(cd->cdc_mode >> 8);
        case 0x05u: return (uint8_t)(cd->cdc_mode & 0xFFu);
        case 0x06u: return (uint8_t)(cd->hint_vector >> 8);
        case 0x07u: return (uint8_t)(cd->hint_vector & 0xFFu);
        case 0x08u: return (uint8_t)(cd->cdc_host_data >> 8);
        case 0x09u: return (uint8_t)(cd->cdc_host_data & 0xFFu);
        case 0x0Au: return (uint8_t)(cd->cdc_dma_addr >> 8);
        case 0x0Bu: return (uint8_t)(cd->cdc_dma_addr & 0xFFu);
        case 0x0Cu: return (uint8_t)((cd->stopwatch >> 8) & 0x0Fu);
        case 0x0Du: return (uint8_t)(cd->stopwatch & 0xFFu);
        case 0x0Eu: return cd->comm_flag_main;
        case 0x0Fu: return cd->comm_flag_sub;
        default:
            break;
    }

    /* 0xA12010 - 0xA1201F: COMM0..COMM7 Command Words */
    if (off >= 0x10u && off <= 0x1Fu) {
        uint32_t idx = (off - 0x10u) >> 1;
        uint16_t w   = cd->comm_cmd[idx & 7u];
        return (off & 1u) ? (uint8_t)(w & 0xFFu) : (uint8_t)(w >> 8);
    }

    /* 0xA12020 - 0xA1202F: STAT0..STAT7 Status Words */
    if (off >= 0x20u && off <= 0x2Fu) {
        uint32_t idx = (off - 0x20u) >> 1;
        uint16_t w   = cd->comm_status[idx & 7u];
        return (off & 1u) ? (uint8_t)(w & 0xFFu) : (uint8_t)(w >> 8);
    }

    return 0x00u;
}

uint16_t yd_md_cd_gate_read16(void *ctx, uint32_t addr) {
    uint8_t hi = yd_md_cd_gate_read8(ctx, addr & ~1u);
    uint8_t lo = yd_md_cd_gate_read8(ctx, (addr & ~1u) + 1u);
    return (uint16_t)(((uint16_t)hi << 8) | (uint16_t)lo);
}

void yd_md_cd_gate_write8(void *ctx, uint32_t addr, uint8_t val) {
    yd_md_cd_t *cd = (yd_md_cd_t *)ctx;
    if (!cd) {
        return;
    }
    uint32_t off = addr & 0x3Fu;

    switch (off) {
        case 0x00u:
            /* 0xA12000: Bit 0 = IFL2 (Trigger Sub-CPU Level 2 Interrupt) */
            if ((val & YD_MCD_CTRL_IFL2) != 0u && cd->sub_int2_enabled) {
                cd->sub_int2_pending = true;
            }
            return;
        case 0x01u:
            /* 0xA12001: Bit 1 = SBRQ (Sub-CPU BusReq), Bit 0 = SRES (Sub-CPU Reset) */
            cd->sub_reset_released = (val & YD_MCD_CTRL_SRES) != 0u;
            cd->sub_busreq         = (val & YD_MCD_CTRL_SBRQ) != 0u;
            return;
        case 0x02u:
            /* 0xA12002: PRG-RAM Write-Protect Mask */
            cd->prg_wp_mask = val;
            return;
        case 0x03u: {
            /* 0xA12003: Bits 7..6 = PRG Bank, Bit 2 = MODE, Bit 1 = DMNA */
            cd->prg_bank = (uint8_t)((val >> 6) & 0x03u);
            bool new_1m  = (val & YD_MCD_MEM_MODE_1M) != 0u;
            cd->word_ram_1m_mode = new_1m;
            if ((val & YD_MCD_MEM_DMNA) != 0u) {
                cd->word_ram_dmna = true;
                if (!new_1m) {
                    /* In 2M mode, Main-CPU setting DMNA=1 hands Word RAM to Sub-CPU (RET=0) */
                    cd->word_ram_ret = false;
                }
            }
            return;
        }
        case 0x04u:
            cd->cdc_mode = (uint16_t)((cd->cdc_mode & 0x00FFu) | ((uint16_t)val << 8));
            return;
        case 0x05u:
            cd->cdc_mode = (uint16_t)((cd->cdc_mode & 0xFF00u) | (uint16_t)val);
            return;
        case 0x06u:
            cd->hint_vector = (uint16_t)((cd->hint_vector & 0x00FFu) | ((uint16_t)val << 8));
            return;
        case 0x07u:
            cd->hint_vector = (uint16_t)((cd->hint_vector & 0xFF00u) | (uint16_t)val);
            return;
        case 0x0Cu:
        case 0x0Du:
            cd->stopwatch             = 0u;
            cd->stopwatch_cycle_accum = 0u;
            return;
        case 0x0Eu:
        case 0x0Fu:
            /* On Main-CPU, both 8-bit writes to 0xA1200E and 0xA1200F write CFM (0xA1200E) */
            cd->comm_flag_main = val;
            return;
        default:
            break;
    }

    /* 0xA12010 - 0xA1201F: COMM0..COMM7 (Main-CPU R/W) */
    if (off >= 0x10u && off <= 0x1Fu) {
        uint32_t idx = (off - 0x10u) >> 1;
        if ((off & 1u) == 0u) {
            cd->comm_cmd[idx & 7u] = (uint16_t)((cd->comm_cmd[idx & 7u] & 0x00FFu) | ((uint16_t)val << 8));
        } else {
            cd->comm_cmd[idx & 7u] = (uint16_t)((cd->comm_cmd[idx & 7u] & 0xFF00u) | (uint16_t)val);
        }
    }
    /* Note: 0xA12020 - 0xA1202F (STAT0..STAT7) are read-only from Main-CPU */
}

void yd_md_cd_gate_write16(void *ctx, uint32_t addr, uint16_t val) {
    yd_md_cd_t *cd = (yd_md_cd_t *)ctx;
    if (!cd) {
        return;
    }
    uint32_t off = addr & 0x3Eu;
    if (off == 0x0Eu) {
        /* 16-bit write to 0xA1200E from Main-CPU updates CFM using high byte (or low byte on odd write) */
        cd->comm_flag_main = (uint8_t)(val >> 8);
        return;
    }
    yd_md_cd_gate_write8(ctx, off, (uint8_t)(val >> 8));
    yd_md_cd_gate_write8(ctx, off + 1u, (uint8_t)(val & 0xFFu));
}
