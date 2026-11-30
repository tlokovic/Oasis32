# Oasis32 Hardware

## Hardware Summary

The main system components are as follows:

* **CPU: Raspberry Pi Pico 2:** Can be programmed in C++, ARM assembly, or RISC-V assembly.  [Source from Digikey](https://www.digikey.com/short/9jjv5q9v)
* **Display: Adafruit DVI Sock:** Provides an HDMI port and can expose a simple framebuffer
to C++ or assembly as a DMA region.  [Source from Adafruit](https://www.adafruit.com/product/5957)
* **Keyboard/Mouse: CH9350 Dual USB Host-to-UART ASIC:** USB HID controller that supports a keyboard and mouse, handles USB negotiation, and translates incoming HID packets into framed serial datagrams over UART. This provides access to modern keyboard/mouse without a full USB software stack. [Source from Amazon](https://www.amazon.com/dp/B0FR94RZ82?ref=ppx_yo2ov_dt_b_fed_asin_title)
* **Storage: SD Card Breakout Board:** This uses full-sized SD cards which can be accessed as block devices directly with SPI. [Source from Digikey](https://www.digikey.com/short/t37tp9rr)
* **Serial Debugging: Adafruit CP2102N:** Provides a USB-C port which presents to a host machine as a terminal device, while
presenting to the Pico as simple UART. [Source on Adafruit](https://www.adafruit.com/product/5335)
* **Audio: Piezo Buzzer:** Provides simple beeps, driven by PWM pins on the Pico. [Source on Adafruit](https://www.adafruit.com/product/160)
* **Status: LEDs:** Three programmable LEDs, driven by GPIO pins.
* **Reset: Momentary Button:** A button that resets the Pico.

## Hardware/wiring details

### CPU: Raspberry Pi Pico 2

For now, power is provided to the Pico over the same built-in Micro USB port that is used to program the device. This
provides for no built-in power switch, so for now the computer is powered on by plugging in, and powered off by unplugging
it.

A later iteration will provide a power switch (over VSYS).

### Display: Adafruit DVI Sock

This sock is built specifically around the Pico, and uses the following connections:

| Pico  | DVI Sock |
| ------------- | ------------- |
| Pin 39 / VSYS 5V | 5V |
| Pin 16 / GP12 | D0+ |
| Pin 17 / GP13 | D0- |
| Pin 18 / GND | GND |
| Pin 19 / GP14 | CK+ |
| Pin 20 / GP15 | CK- |
| Pin 21 / GP16 | D2+ |
| Pin 22 / GP17 | D2- |
| Pin 23 / GND | GND |
| Pin 24 / GP18 | D1+ |
| Pin 25 / GP19 | D1- |

IMPORTANT: Though [this Adafruit tutorial](https://learn.adafruit.com/adafruit-dvi-sock-for-pico) claims that it's not necessary to connect 5V to the DVI sock, failing to do so reduces the reliability of DVI signal lock-on, and prevents it from working entirely on some older TVs.

### Keyboard/Mouse: CH9350 Dual USB Host-to-UART ASIC

The CH9350 acts as a hardware bridge between standard USB HID peripherals (keyboards, mice) and an asynchronous serial UART interface (`CH9350DS.PDF §5, pp. 4–13`). It handles USB enumeration and protocol negotiation entirely in silicon, translating HID reports into framed serial datagrams over UART.

#### Hardware DIP Switch Configuration

The module features a 5-position DIP switch that directly sets the strapping configuration pins of the CH9350 (`CH9350DS.PDF §5, pp. 3–4`).

##### Switch Orientation & Logic Levels
* **Left Position (marked `1` on PCB, away from `ON`):** Switch OPEN / OFF. The CH9350 internal pull-ups pull the pin to **3.3V Logic High (`1`)**.
* **Right Position (marked `0` on PCB, towards `ON`):** Switch CLOSED / ON. Shorts the strapping pin to **GND Logic Low (`0`)**.

##### Required Switch Settings: Lower Computer Mode, 115200 Baud, State 2

To operate as a standalone USB host streaming clean HID events to the Pico 2, configure the 5 switches as follows:

| Switch # | Strapping Pin | Target Level | Physical Position | Configuration Function & Datasheet Citation |
|:---:|:---:|:---:|:---:|:---|
| **1** | `SEL` | **`1`** | **LEFT** | **Lower Computer (Host) Mode** (`CH9350DS.PDF §5, Pin 45, p. 4`). Configures the chip as a USB Host to manage keyboard and mouse devices. (`0` = Upper Computer / USB Device mode). |
| **2** | `BA1` | **`1`** | **LEFT** | **Baud Rate Bit 1 = High** (`CH9350DS.PDF §7.1.7, Table 7-2, p. 6`). |
| **3** | `BA0` | **`1`** | **LEFT** | **Baud Rate Bit 0 = High** (`BA1:BA0 = 11` selects **115,200 baud**). |
| **4** | `S1` | **`1`** | **LEFT** | **Working State Bit 1 = High** (`CH9350DS.PDF §7.1.6, Table 7-1, p. 6`). |
| **5** | `S0` | **`0`** | **RIGHT** | **Working State Bit 0 = Low** (`S1:S0 = 10` selects **State 2**). |

```text
       [ 1 ]       [ 0 ]
         │           │
     ┌───┴───────────┴───┐
  1  │ [███]             │  SEL  = 1 (Host Mode)
  2  │ [███]             │  BA1  = 1 \_ 115,200 Baud
  3  │ [███]             │  BA0  = 1 /
  4  │ [███]             │  S1   = 1 \_ State 2 (Fixed HID Datagrams)
  5  │             [███] │  S0   = 0 /
     └───────────────────┘
```
*(Summary: **Push levers 1, 2, 3, and 4 to the LEFT; leave lever 5 to the RIGHT**).*

##### Why State 2 (`S1=1, S0=0`)?
* **Default State 0/1 (`S1=1, S0=1`):** Designed for paired CH9350 extension cables. In State 0/1, the lower computer continuously transmits status request ping packets (`0x57 0xAB 0x82 0xA*`) every 66 ms to 1 s and expects a handshake reply frame from the host, with variable-length `0x88` key frames requiring checksum verification (`CH9350DS.PDF §7.2.3.1, p. 9`).
* **State 2 (`S1=1, S0=0`):** Designed for direct microcontroller integration (`CH9350DS.PDF §7.2.3.3, pp. 9–11`). It operates strictly **one-way** from CH9350 to Pico without any handshaking, polling frames, or keep-alive replies:
  * **Keyboard Datagram (Fixed 11 bytes):**
    ```text
    0x57 0xAB 0x01 [Mod] 0x00 [Key1] [Key2] [Key3] [Key4] [Key5] [Key6]
    ```
    Where `Mod` is the standard 8-bit USB modifier bitmap (Ctrl, Shift, Alt, GUI) followed by up to 6 pressed USB HID keycodes.
  * **Relative Mouse Datagram (Fixed 7 bytes):**
    ```text
    0x57 0xAB 0x02 [Buttons] [dX] [dY] [Wheel]
    ```

#### Connections to Pico 2

| CH9350 Module Pin | Pico 2 Pin | Electrical Function |
|:---|:---|:---|
| **`5V`** | **Pin 39 (`VSYS`)** | Supplies 5V VBUS power to the connected USB keyboard and mouse. |
| **`GND`** | **Pin 38 or Pin 8 (`GND`)** | Common system ground. |
| **`TX`** | **Pin 27 (`GP21` / `UART1 RX`)** | Asynchronous serial datagram stream from CH9350 into Pico. |
| **`RX`** | **Pin 26 (`GP20` / `UART1 TX`)** | Pico transmit line back to CH9350 (optional in State 2, but wired for completeness). |
| **`485控制`** | *Leave unconnected* | `TNOW` transmit status pin used for half-duplex RS-485 direction switching. |

### Storage: SD Card Breakout Board

This is accessed via SPI, and uses the following connections:

| Pico  | SD Breakout |
| ------------- | ------------- |
| Pin 36 / 3V3 Out | VD |
| GND | GD |
| Pin 4 / GP2 / SPI0 SCK | CK |
| Pin 5 / GP3 / SPI0 TX | CMD |
| Pin 6 / GP4 / SPI0 RX | D0 |
| Pin 7 / GP5 / SPI0 CSn | D3 |
| Pin 9 / GP6 | CD |
| GND | Shield / Mounting Hole *(jumpered to GD on BRK-SD v2.0)* |

**Note (Card Detect on BRK-SD v2.0):** On the Saiko Systems BRK-SD v2.0 breakout, the `CD` switch closes to the connector shield (accessible via the plated mounting holes, which are not internally tied to `GD`). Jumpering a mounting hole to `GD` (`GND`) makes `GP6` (`CD`) an active-LOW input (`0` when a card is seated, `1` when empty) when configured with an internal pull-up (`PUE = 1, PDE = 0`), which also avoids `RP2350-E9` pull-down latching.

### Serial Debugging: Adafruit CP2102N

This is accessed via UART, and uses the following connections:

| Pico  | CP2102N |
| ------------- | ------------- |
| GND | GND |
| Pin 1 / GP0 / UART0 TX | RXD |
| Pin 2 / GP1 / UART0 RX | TXD |

### Audio: Piezo Buzzer

This is driven by one of the Pico's PWMs, and uses the following connections:

| Pico  | Piezo |
| ------------- | ------------- |
| GND | - |
| Pin 29 / GP22 / PWM3 A | + |

### Status: LEDs

These provide simple feedback for debugging. Each LED must have an appropriate current-limiting resistor (220Ω to 1kΩ) inline with its + or - side.

The red LED uses the following connections:

| Pico  | Red LED |
| ------------- | ------------- |
| GND | - |
| Pin 31 / GP26 A0 | + |

The green LED uses the following connections:

| Pico  | Green LED |
| ------------- | ------------- |
| GND | - |
| Pin 32 / GP27 A1 | + |

The blue LED uses the following connections:

| Pico  | Blue LED |
| ------------- | ------------- |
| GND | - |
| Pin 34 / GP28 A2 | + |

### Reset: Momentary Button

When pressed, this pulls the Pico's `RUN` line low, triggering a hardware reset. Holding the Pico's onboard `BOOTSEL` button while pressing and releasing the reset button enters USB Mass Storage (`UF2`) flashing mode without unplugging power.

It uses the following connections:

| Pico  | Reset Button |
| ------------- | ------------- |
| GND | - |
| Pin 30 / RUN | + |
