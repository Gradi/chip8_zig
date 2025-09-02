const std = @import("std");


pub const Error = error {
    IPOutOfRange,
    OpCodeMachineLanguage,
    SubroutinesEmptyReturn,
    BNNNIpOutOfRange,
    ExpectKeyPress,
    FX29DigitOutOfHexValue,
    RegIOutOfRange,
    KeyAddrOutOfRange,
    DrawSpriteDataOutOfRange,
    JumpAddrOutOfRange,
    SubroutineOverflow,
    RomTooBig,
    UnknownOpcode
};

const OpCodeArguments = packed struct {
    reg_x: u4,
    reg_y: u4,
    nnn: u12,
};

pub const KeyPressed = union(enum) {
    no_key_pressed: void,
    key_pressed: u8
};


const max_ram_size_bytes = 4096;

const max_registers_count = 16;
const max_registers_size_bytes = max_registers_count * 1;

pub const max_display_width_pixels = 64;
pub const max_display_height_pixels = 32;
const max_display_size_bytes = (max_display_width_pixels * max_display_height_pixels) / 8;
const max_display_width_bytes = max_display_width_pixels / 8;
const max_display_height_bytes = max_display_height_pixels / 8;

const max_subroutines_count = 64;
const max_subroutines_size_bytes = max_subroutines_count * @sizeOf(u32);

pub const max_buttons_count = 16;

const max_total_memory_for_cpu_state =
    max_ram_size_bytes +
    max_registers_size_bytes +
    max_display_size_bytes +
    max_subroutines_size_bytes;


const start_ip = 0x200;
const reg_vf = 0xf;
const default_rnd_seed = 0x0;
const index_of_hex_graphic = 0x0;
const width_of_hex_graphic_in_bytes = 5;


pub const CPU = struct {
    // Heap allocated memory for the whole CPU state.
    all_memory: []u8,
    allocator: std.mem.Allocator,

    random: std.Random.Xoshiro256,

    ram: []u8,
    registers: []u8,
    video_ram: []u8,
    subroutines: []u32,

    ip: u32,
    reg_i: u32,
    reg_delay_timer: u32,
    reg_sound_timer: u32,
    subroutines_count: u32,
    total_ticks: u64
};


pub fn init(allocator: std.mem.Allocator) !CPU {
    const all_memory = try allocator.alloc(u8, max_total_memory_for_cpu_state);
    @memset(all_memory, 0);

    var fb_alloc = std.heap.FixedBufferAllocator.init(all_memory);
    var temp_allocator = fb_alloc.allocator();

    var cpu = CPU{
        .all_memory = all_memory,
        .allocator = allocator,

        .random = std.Random.Xoshiro256.init(default_rnd_seed),

        .ram = try temp_allocator.alloc(u8, max_ram_size_bytes),
        .registers = try temp_allocator.alloc(u8, max_registers_size_bytes),
        .video_ram = try temp_allocator.alloc(u8, max_display_size_bytes),
        .subroutines = try temp_allocator.alloc(u32, max_subroutines_count),

        .ip = start_ip,
        .reg_i = 0,
        .reg_delay_timer = 0,
        .reg_sound_timer = 0,
        .subroutines_count = 0,
        .total_ticks = 0
    };
    reset(&cpu);
    return cpu;
}


pub fn deinit(self: *const CPU) void {
    self.allocator.free(self.all_memory);
}


pub fn reset(self: *CPU) void {
    @memset(self.all_memory, 0);
    self.ip = start_ip;
    self.reg_i = 0;
    self.reg_delay_timer = 0;
    self.reg_sound_timer = 0;
    self.subroutines_count = 0;
    self.total_ticks = 0;
    self.random.seed(default_rnd_seed);
    fillFontData(self);
}

pub fn loadRom(self: *CPU, rom: []const u8) Error!void {
    if (rom.len > (max_ram_size_bytes - start_ip)) {
        return Error.RomTooBig;
    }

    @memcpy(self.ram[start_ip..(start_ip+rom.len)], rom);
}


pub fn tick(self: *CPU, keyboard_state: *const[16] bool, key_pressed_event: KeyPressed) Error!void {
    if (self.ip > (self.ram.len - 1)) {
        return Error.IPOutOfRange;
    }

    const opcode: u16 = (@as(u16, self.ram[self.ip]) << 8) | (@as(u16, self.ram[self.ip+1]));
    var next_ip = self.ip +% 2;

    if (isOpcodeMatch(opcode, "00E0")) |_| {
        @memset(self.video_ram, 0);
    }

    else if (isOpcodeMatch(opcode, "00EE")) |_| {
        if (self.subroutines_count == 0) {
            return Error.SubroutinesEmptyReturn;
        }
        self.subroutines_count -|= 1;
        next_ip = self.subroutines[self.subroutines_count];
    }

    else if (isOpcodeMatch(opcode, "0NNN")) |_| {
        return Error.OpCodeMachineLanguage;
    }

    else if (isOpcodeMatch(opcode, "1NNN")) |ok| {
        next_ip = @as(u32, ok.nnn);
        try checkValidJumpAddr(next_ip);
    }

    else if (isOpcodeMatch(opcode, "2NNN")) |ok| {
        try checkValidJumpAddr(@as(u32, ok.nnn));
        if (self.subroutines_count >= max_subroutines_count) {
            return Error.SubroutineOverflow;
        }
        self.subroutines[self.subroutines_count] = next_ip;
        self.subroutines_count +|= 1;
        next_ip = @as(u32, ok.nnn);
    }

    else if (isOpcodeMatch(opcode, "3XNN")) |ok| {
        const nnn: u8 = @truncate(ok.nnn);
        if (self.registers[ok.reg_x] == nnn) {
            next_ip = next_ip +% 2;
        }
    }

    else if (isOpcodeMatch(opcode, "4XNN")) |ok| {
        const nnn: u8 = @truncate(ok.nnn);
        if (self.registers[ok.reg_x] != nnn) {
            next_ip = next_ip +% 2;
        }
    }

    else if (isOpcodeMatch(opcode, "5XY0")) |ok| {
        if (self.registers[ok.reg_x] == self.registers[ok.reg_y]) {
            next_ip = next_ip +% 2;
        }
    }

    else if (isOpcodeMatch(opcode, "6XNN")) |ok| {
        const nnn: u8 = @truncate(ok.nnn);
        self.registers[ok.reg_x] = nnn;
    }

    else if (isOpcodeMatch(opcode, "7XNN")) |ok| {
        const nnn: u8 = @truncate(ok.nnn);
        self.registers[ok.reg_x] = self.registers[ok.reg_x] +% nnn;
    }

    else if (isOpcodeMatch(opcode, "8XY0")) |ok| {
        self.registers[ok.reg_x] = self.registers[ok.reg_y];
    }

    else if (isOpcodeMatch(opcode, "8XY1")) |ok| {
        self.registers[ok.reg_x] = self.registers[ok.reg_x] | self.registers[ok.reg_y];
    }

    else if (isOpcodeMatch(opcode, "8XY2")) |ok| {
        self.registers[ok.reg_x] = self.registers[ok.reg_x] & self.registers[ok.reg_y];
    }

    else if (isOpcodeMatch(opcode, "8XY3")) |ok| {
        self.registers[ok.reg_x] = self.registers[ok.reg_x] ^ self.registers[ok.reg_y];
    }

    else if (isOpcodeMatch(opcode, "8XY4")) |ok| {
        var result: u8 = 0;
        var overflow: u8 = 0;
        result, overflow = @addWithOverflow(self.registers[ok.reg_x], self.registers[ok.reg_y]);
        self.registers[ok.reg_x] = result;
        self.registers[reg_vf] = overflow;
    }

    else if (isOpcodeMatch(opcode, "8XY5")) |ok| {
        var result: u8 = 0;
        var overflow: u8 = 0;
        result, overflow = @subWithOverflow(self.registers[ok.reg_x], self.registers[ok.reg_y]);
        self.registers[ok.reg_x] = result;
        self.registers[reg_vf] = (~overflow) & 0x01;
    }

    else if (isOpcodeMatch(opcode, "8XY6")) |ok| {
        const value = self.registers[ok.reg_y];
        self.registers[ok.reg_x] = value >> 1;
        self.registers[reg_vf] = value & 0x01;
    }

    else if (isOpcodeMatch(opcode, "8XY7")) |ok| {
        var result: u8 = 0;
        var overflow: u8 = 0;
        result, overflow = @subWithOverflow(self.registers[ok.reg_y], self.registers[ok.reg_x]);
        self.registers[ok.reg_x] = result;
        self.registers[reg_vf] = (~overflow) & 0x01;
    }

    else if (isOpcodeMatch(opcode, "8XYE")) |ok| {
        const value = self.registers[ok.reg_y];
        self.registers[ok.reg_x] = value << 1;
        self.registers[reg_vf] = (value >> 7) & 0x01;
    }

    else if (isOpcodeMatch(opcode, "9XY0")) |ok| {
        if (self.registers[ok.reg_x] != self.registers[ok.reg_y]) {
            next_ip = next_ip +% 2;
        }
    }

    else if (isOpcodeMatch(opcode, "ANNN")) |ok| {
        self.reg_i = @as(u32, ok.nnn);
    }

    else if (isOpcodeMatch(opcode, "BNNN")) |ok| {
        next_ip = ok.nnn;
        next_ip +%= @as(u32, self.registers[0]);
        try checkValidJumpAddr(next_ip);
    }

    else if (isOpcodeMatch(opcode, "CXNN")) |ok| {
        var value = [1]u8{0};
        self.random.fill(&value);
        const nnn: u8 = @truncate(ok.nnn);
        self.registers[ok.reg_x] = value[0] & nnn;
    }

    else if (isOpcodeMatch(opcode, "DXYN")) |ok| {
        const x: u8 = self.registers[ok.reg_x];
        const y: u8 = self.registers[ok.reg_y];
        const n: u8 = @truncate(ok.nnn);
        try drawSprite(self, x, y, n);
    }

    else if (isOpcodeMatch(opcode, "EX9E")) |ok| {
        const key = self.registers[ok.reg_x];
        try checkValidKeyAddr(key);
        if (keyboard_state[key]) {
            next_ip = next_ip +% 2;
        }
    }

    else if (isOpcodeMatch(opcode, "EXA1")) |ok| {
        const key = self.registers[ok.reg_x];
        try checkValidKeyAddr(key);
        if (!keyboard_state[key]) {
            next_ip = next_ip +% 2;
        }
    }

    else if (isOpcodeMatch(opcode, "FX07")) |ok| {
        self.registers[ok.reg_x] = @truncate(self.reg_delay_timer);
    }

    else if (isOpcodeMatch(opcode, "FX0A")) |ok| {
        switch (key_pressed_event) {
            .no_key_pressed => return Error.ExpectKeyPress,
            .key_pressed => |key_index| {
                self.registers[ok.reg_x] = key_index;
            }
        }
    }

    else if (isOpcodeMatch(opcode, "FX15")) |ok| {
        self.reg_delay_timer = self.registers[ok.reg_x];
    }

    else if (isOpcodeMatch(opcode, "FX18")) |ok| {
        self.reg_sound_timer = self.registers[ok.reg_x];
    }

    else if (isOpcodeMatch(opcode, "FX1E")) |ok| {
        self.reg_i +%= self.registers[ok.reg_x];
    }

    else if (isOpcodeMatch(opcode, "FX29")) |ok| {
        const digit = self.registers[ok.reg_x];
        if (digit > 16) {
            return Error.FX29DigitOutOfHexValue;
        }
        self.reg_i = index_of_hex_graphic + (digit * width_of_hex_graphic_in_bytes);
    }

    else if (isOpcodeMatch(opcode, "FX33")) |ok| {
        const value = self.registers[ok.reg_x];
        if (self.reg_i >= (self.ram.len - 3)) {
            return Error.RegIOutOfRange;
        }

        self.ram[self.reg_i] = ((value / 100) % 10);
        self.ram[self.reg_i+1] = ((value / 10) % 10);
        self.ram[self.reg_i+2] = (value % 10);
    }

    else if (isOpcodeMatch(opcode, "FX55")) |ok| {
        const max = @as(u32, ok.reg_x);
        if (self.reg_i >= (self.ram.len -| max)) {
            return Error.RegIOutOfRange;
        }

        var i: u32 = 0;
        while (i <= max) {
            self.ram[self.reg_i + i] = self.registers[i];
            i = i + 1;
        }
        self.reg_i = self.reg_i + max + 1;
    }

    else if (isOpcodeMatch(opcode, "FX65")) |ok| {
        const max = @as(u32, ok.reg_x);
        if (self.reg_i >= (self.ram.len - max)) {
            return Error.RegIOutOfRange;
        }

        var i: u32 = 0;
        while (i <= max) {
            self.registers[i] = self.ram[self.reg_i + i];
            i = i + 1;
        }
        self.reg_i = self.reg_i + max + 1;
    }

    else {
        return Error.UnknownOpcode;
    }

    self.ip = next_ip;
    self.total_ticks +|= 1;
}


pub fn tickTimer(self: *CPU) void {
    self.reg_delay_timer -|= 1;
    self.reg_sound_timer -|= 1;
}


pub inline fn getXYPixel(self: *const CPU, x: u32, y: u32) u1 {
    if (x >= max_display_width_pixels) return 0;
    if (y >= max_display_height_pixels) return 0;

    const pixel_index = y * max_display_width_pixels + x;
    const byte_index = pixel_index / 8;
    const offset = pixel_index % 8;

    const pixel_value = self.video_ram[byte_index];
    return @truncate((pixel_value >> @truncate(7 - offset)) & 0x1);
}

pub inline fn xorXYPixel(self: *CPU, x: u32, y: u32, value: u32) void {
    if (x >= max_display_width_pixels) return;
    if (y >= max_display_height_pixels) return;

    const pixel_offset = y * max_display_width_pixels + x;
    const byte_offset = pixel_offset / 8;
    const bit_offset = pixel_offset % 8;

    const current_value: u8 = self.video_ram[byte_offset];
    const new_value: u8 = if (value != 0) (@as(u8, 0x1) << @truncate(7 - bit_offset)) else 0;

    self.video_ram[byte_offset] = current_value ^ new_value;
}


fn isOpcodeMatch(opcode: u16, pattern: *const [4:0]u8) ?OpCodeArguments {
    var reg_x: u32 = 0;
    var reg_y: u32 = 0;
    var nnn : u32 = 0;

    for (pattern, 0..) |pattern_char, index| {
        const good_index: u4 = @truncate(index);
        const iopcode: u32 = (opcode >> (12 - (4 * good_index))) & 0x0f;

        if (pattern_char == 'X') {
            reg_x = iopcode;
        }
        else if (pattern_char == 'Y') {
            reg_y = iopcode;
        }
        else if (pattern_char == 'N') {
            nnn |= (@as(u32, iopcode) << (4 * (3 - good_index)));
        }
        else if (isHexChar(pattern_char)) |value| {
            if (iopcode != value) {
                return null;
            }
        }
        else {
            @panic("Invalid pattern char.");
        }
    }

    return OpCodeArguments{
        .reg_x = @truncate(reg_x),
        .reg_y = @truncate(reg_y),
        .nnn = @truncate(nnn)
    };
}


/// This array hold font char of hex digits.
const font_data = [16*5]u8 {
0xF0,0x90,0x90,0x90,0xF0,0x20,0x60,0x20,0x20,0x70,
0xF0,0x10,0xF0,0x80,0xF0,0xF0,0x10,0xF0,0x10,0xF0,
0x90,0x90,0xF0,0x10,0x10,0xF0,0x80,0xF0,0x10,0xF0,
0xF0,0x80,0xF0,0x90,0xF0,0xF0,0x10,0x20,0x40,0x40,
0xF0,0x90,0xF0,0x90,0xF0,0xF0,0x90,0xF0,0x10,0xF0,
0xF0,0x90,0xF0,0x90,0x90,0xE0,0x90,0xE0,0x90,0xE0,
0xF0,0x80,0x80,0x80,0xF0,0xE0,0x90,0x90,0x90,0xE0,
0xF0,0x80,0xF0,0x80,0xF0,0xF0,0x80,0xF0,0x80,0x80
};

fn fillFontData(self: *CPU) void {
    @memcpy(self.ram[index_of_hex_graphic..index_of_hex_graphic+5*16], &font_data);
}


fn drawSprite(self: *CPU, x: u8, y: u8, n: u8) Error!void {
    const sprite_data_start: u32 = @truncate(self.reg_i % self.ram.len);
    const sprite_data_end: u32 = @truncate((self.reg_i +% @as(u32, n)) % self.ram.len);

    if (sprite_data_end < sprite_data_start) return;

    const sprite_data = self.ram[sprite_data_start .. sprite_data_end];
    const xx = x % max_display_width_pixels;
    const yy = y % max_display_height_pixels;

    var vf: bool = false;

    for (sprite_data, yy..) |pixel, row_i| {
        inline for (0..8) |pixel_i| {
            const current_pixel: u1 = if (vf) 0 else getXYPixel(self, @truncate(xx + pixel_i), @truncate(row_i));
            const new_pixel: u32 = (pixel >> @truncate(7 - pixel_i)) & 0x01;

            xorXYPixel(self, @truncate(xx + pixel_i), @truncate(row_i), new_pixel);

            vf = vf or (current_pixel == 1 and new_pixel == 0);
        }
    }

    if (vf) {
        self.registers[reg_vf] = 1;
    }
    else {
        self.registers[reg_vf] = 0;
    }
}


fn isHexChar(char: u8) ?u8 {
    if (char >= '0' and char <= '9') {
        return char - '0';
    }
    else if (char >= 'A' and char <= 'F') {
        return 10 + (char - 'A');
    }
    else {
        return null;
    }
}


fn checkValidKeyAddr(key: u8) Error!void {
    if (key > 16) {
        return Error.KeyAddrOutOfRange;
    }
}

fn checkValidJumpAddr(addr: u32) Error!void {
    if (addr < start_ip or addr > max_ram_size_bytes) {
        return Error.JumpAddrOutOfRange;
    }
}


fn isAnyPixelChangedToUnset(old_pixel: u8, new_pixel: u8) bool {
    for (0 .. 8) |i| {
        const op: u8 = old_pixel & (@as(u8, 0x1) << @truncate(i));
        const np: u8 = new_pixel & (@as(u8, 0x1) << @truncate(i));

        if (op != 0 and np == 0) {
            return true;
        }
    }

    return false;
}




// Tests


test "isHexChar" {
    const inputs = [_][2]u8 {
        .{ '0', 0 },
        .{ '1', 1 },
        .{ '2', 2 },
        .{ '3', 3 },
        .{ '4', 4 },
        .{ '5', 5 },
        .{ '6', 6 },
        .{ '7', 7 },
        .{ '8', 8 },
        .{ '9', 9 },
        .{ 'A', 10 },
        .{ 'B', 11 },
        .{ 'C', 12 },
        .{ 'D', 13 },
        .{ 'E', 14 },
        .{ 'F', 15 },
    };

    for (inputs) |input| {
        if (isHexChar(input[0])) |number| {
            try std.testing.expect(number == input[1]);
        }
        else {
            @panic("test failed");
        }
    }

    try std.testing.expect(isHexChar('X') == null);
    try std.testing.expect(isHexChar('Y') == null);
    try std.testing.expect(isHexChar('N') == null);
    try std.testing.expect(isHexChar('G') == null);
    try std.testing.expect(isHexChar('O') == null);
}


test "@subWithOverflow works as i expect" {
    var result: u8 = 0;
    var overflow: u8 = 0;
    result, overflow = @subWithOverflow(@as(u8, 1), @as(u8, 200));
    try std.testing.expect(result == 0x39);
    try std.testing.expect(overflow == 0x1);
}


test "@addWithOverflow works as i expect" {
    var result: u8 = 0;
    var overflow: u8 = 0;
    result, overflow = @addWithOverflow(@as(u8, 255), @as(u8, 255));
    try std.testing.expect(result == 254);
    try std.testing.expect(overflow == 1);
}

test "0NNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);

    for (0..16) |x| {
        for (0..16) |y| {
            reset(&cpu);
            try std.testing.expectError(Error.OpCodeMachineLanguage, testTick(&cpu, @truncate(x), @truncate(y)));
        }
    }
}

test "00E0" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);

    try std.testing.expect(std.mem.allEqual(u8, cpu.video_ram, 0));
    @memset(cpu.video_ram, 0xff);
    try std.testing.expect(std.mem.allEqual(u8, cpu.video_ram, 0xff));
    try testTick(&cpu, 0x00, 0xE0);
    try std.testing.expect(std.mem.allEqual(u8, cpu.video_ram, 0x00));
}

test "00EE" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);

    try std.testing.expectError(Error.SubroutinesEmptyReturn, testTick(&cpu, 0x00, 0xEE));
    reset(&cpu);
    cpu.subroutines_count += 1;
    cpu.subroutines[0] = 0x456;
    try testTick(&cpu, 0x00, 0xEE);
    try std.testing.expect(cpu.subroutines_count == 0);
    try std.testing.expect(cpu.ip == 0x456);
}

test "1NNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);

    try testTick(&cpu, 0x12, 0x34);
    try std.testing.expect(cpu.ip == 0x234);
}

test "2NNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;

    cpu.ram[0x456] = 0x00;
    cpu.ram[0x457] = 0xEE;
    try testTick(&cpu, 0x24, 0x56);
    try std.testing.expect(cpu.ip == 0x456);
    try std.testing.expect(cpu.subroutines_count == 1);
    try std.testing.expect(cpu.subroutines[0] == 0x202);
    try tick(&cpu, &buttons, .no_key_pressed);
    try std.testing.expect(cpu.ip == 0x202);
    try std.testing.expect(cpu.subroutines_count == 0);
}

test "3XNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |reg| {
        for(0..256) |nn| {
            reset(&cpu);

            cpu.registers[reg] = @truncate(nn);
            try testTick(&cpu, @as(u8, 0x30) | @as(u8, @truncate(reg)), @truncate(nn));
            try std.testing.expect(cpu.ip == 0x204);
        }
    }

    for (0..16) |reg| {
        for(0..256) |nn| {
            reset(&cpu);

            cpu.registers[reg] = @truncate(nn + 1);
            try testTick(&cpu, @as(u8, 0x30) | @as(u8, @truncate(reg)), @truncate(nn));
            try std.testing.expect(cpu.ip == 0x202);
        }
    }
}

test "4XNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |reg| {
        for(0..256) |nn| {
            reset(&cpu);

            cpu.registers[reg] = @truncate(nn);
            try testTick(&cpu, @as(u8, 0x40) | @as(u8, @truncate(reg)), @truncate(nn));
            try std.testing.expect(cpu.ip == 0x202);
        }
    }

    for (0..16) |reg| {
        for(0..256) |nn| {
            reset(&cpu);

            cpu.registers[reg] = @truncate(nn + 1);
            try testTick(&cpu, @as(u8, 0x40) | @as(u8, @truncate(reg)), @truncate(nn));
            try std.testing.expect(cpu.ip == 0x204);
        }
    }
}

test "5XY0" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |x| {
        for (0..16) |y| {
            for (0..256) |value| {
                reset(&cpu);

                cpu.registers[x] = @truncate(value);
                cpu.registers[y] = @truncate(value);
                try testTick(&cpu, @as(u8, 0x50) | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)));
                try std.testing.expect(cpu.ip == 0x204);
            }
        }
    }

    for (0..16) |x| {
        for (0..16) |y| {
            for (0..256) |value| {
                for (0..256) |value2| {
                    if (value == value2) continue;

                    reset(&cpu);
                    cpu.registers[x] = @truncate(value);
                    cpu.registers[y] = @truncate(value2);
                    try testTick(&cpu, @as(u8, 0x50) | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)));
                    try std.testing.expect(x == y or cpu.ip == 0x202);
                }
            }
        }
    }
}

test "6XNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |x| {
        for (0..256) |nn| {
            reset(&cpu);

            try testTick(&cpu, @as(u8, 0x60) | @as(u8, @truncate(x)), @truncate(nn & 0xff));
            try std.testing.expect(cpu.registers[x] == @as(u8, @truncate(nn)));
        }
    }
}

test "7XNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |x| {
        for (0..256) |value0| {
            for(0..256) |value1| {
                reset(&cpu);

                cpu.registers[x] = @truncate(value0);
                try testTick(&cpu, 0x70 | @as(u8, @truncate(x)), @truncate(value1));
                try std.testing.expect(cpu.registers[x] == @as(u8, @truncate(value0 + value1)));
            }
        }
    }
}

test "8XY0" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |x| {
        for(0..16) |y| {
            for (0..256) |value| {
                reset(&cpu);

                cpu.registers[y] = @truncate(value);
                try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)));
                try std.testing.expect(cpu.registers[x] == @as(u8, @truncate(value)));
                try std.testing.expect(cpu.registers[x] == cpu.registers[y]);
            }
        }
    }
}

test "8XY1" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |x| {
        for (0..16) |y| {
            for (0..256) |valuex| {
                for(0..256) |valuey| {

                    reset(&cpu);

                    cpu.registers[x] = @truncate(valuex);
                    cpu.registers[y] = @truncate(valuey);
                    try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)) | 0x01);
                    if (x == y) {
                        try std.testing.expect(cpu.registers[x] == valuey);
                        try std.testing.expect(cpu.registers[y] == valuey);
                    }
                    else {
                        try std.testing.expect(cpu.registers[x] == @as(u8, @truncate(valuex | valuey)));
                        try std.testing.expect(cpu.registers[y] == valuey);
                    }
                }
            }
        }
    }
}

test "8XY2" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |x| {
        for (0..16) |y| {
            for (0..256) |valuex| {
                for(0..256) |valuey| {

                    reset(&cpu);

                    cpu.registers[x] = @truncate(valuex);
                    cpu.registers[y] = @truncate(valuey);
                    try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)) | 0x02);
                    if (x == y) {
                        try std.testing.expect(cpu.registers[x] == valuey);
                        try std.testing.expect(cpu.registers[y] == valuey);
                    }
                    else {
                        try std.testing.expect(cpu.registers[x] == @as(u8, @truncate(valuex & valuey)));
                        try std.testing.expect(cpu.registers[y] == valuey);
                    }
                }
            }
        }
    }
}

test "8XY3" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |x| {
        for (0..16) |y| {
            for (0..256) |valuex| {
                for(0..256) |valuey| {

                    reset(&cpu);

                    cpu.registers[x] = @truncate(valuex);
                    cpu.registers[y] = @truncate(valuey);
                    try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)) | 0x03);
                    if (x == y) {
                        try std.testing.expect(cpu.registers[x] == 0);
                        try std.testing.expect(cpu.registers[y] == 0);
                    }
                    else {
                        try std.testing.expect(cpu.registers[x] == @as(u8, @truncate(valuex ^ valuey)));
                        try std.testing.expect(cpu.registers[y] == valuey);
                    }
                }
            }
        }
    }
}

test "8XY4" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..15) |x| {
        for (0..15) |y| {
            for (0..256) |valuex| {
                for(0..256) |valuey| {

                    reset(&cpu);

                    cpu.registers[x] = @truncate(valuex);
                    cpu.registers[y] = @truncate(valuey);
                    try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)) | 0x04);

                    var expected: u8 = 0;
                    var expected_overflow: u8 = 0;
                    expected, expected_overflow = @addWithOverflow(@as(u8, @truncate(valuex)), @as(u8, @truncate(valuey)));
                    if (x == y) {
                        expected, expected_overflow = @addWithOverflow(@as(u8, @truncate(valuey)), @as(u8, @truncate(valuey)));
                    }
                    try std.testing.expect(cpu.registers[x] == expected);
                    try std.testing.expect(cpu.registers[reg_vf] == expected_overflow);
                }
            }
        }
    }
}

test "8XY5" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..15) |x| {
        for (0..15) |y| {
            for (0..256) |valuex| {
                for(0..256) |valuey| {

                    reset(&cpu);

                    cpu.registers[x] = @truncate(valuex);
                    cpu.registers[y] = @truncate(valuey);
                    try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)) | 0x05);

                    var expected: u8 = 0;
                    var expected_overflow: u8 = 0;
                    expected, expected_overflow = @subWithOverflow(@as(u8, @truncate(valuex)), @as(u8, @truncate(valuey)));
                    if (x == y) {
                        expected, expected_overflow = @subWithOverflow(@as(u8, @truncate(valuey)), @as(u8, @truncate(valuey)));
                    }
                    try std.testing.expect(cpu.registers[x] == expected);
                    try std.testing.expect(cpu.registers[reg_vf] == (~expected_overflow) & 0x01);
                }
            }
        }
    }
}

test "8XY6" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..15) |x| {
        for (0..15) |y| {
            for (0..256) |value| {

                reset(&cpu);

                cpu.registers[x] = 0;
                cpu.registers[y] = @truncate(value);
                try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)) | 0x06);

                try std.testing.expect(cpu.registers[x] == @as(u8, @truncate(value  >> 1)));
                try std.testing.expect(cpu.registers[reg_vf] == @as(u8, @truncate(value & 0x01)));
            }
        }
    }
}

test "8XY7" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..15) |x| {
        for (0..15) |y| {
            for (0..256) |valuex| {
                for(0..256) |valuey| {

                    reset(&cpu);

                    cpu.registers[x] = @truncate(valuex);
                    cpu.registers[y] = @truncate(valuey);
                    try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)) | 0x07);

                    var expected: u8 = 0;
                    var expected_overflow: u8 = 0;
                    expected, expected_overflow = @subWithOverflow(@as(u8, @truncate(valuey)), @as(u8, @truncate(valuex)));
                    if (x == y) {
                        expected, expected_overflow = @subWithOverflow(@as(u8, @truncate(valuey)), @as(u8, @truncate(valuey)));
                    }
                    try std.testing.expect(cpu.registers[x] == expected);
                    try std.testing.expect(cpu.registers[reg_vf] == (~expected_overflow) & 0x01);
                }
            }
        }
    }
}

test "8XYE" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..15) |x| {
        for (0..15) |y| {
            for (0..256) |value| {

                reset(&cpu);

                cpu.registers[x] = 0;
                cpu.registers[y] = @truncate(value);
                try testTick(&cpu, 0x80 | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)) | 0x0E);

                try std.testing.expect(cpu.registers[x] == @as(u8, @truncate(value << 1)));
                try std.testing.expect(cpu.registers[reg_vf] == @as(u8, @truncate((value >> 7) & 0x01)));
            }
        }
    }
}

test "9XY0" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..16) |x| {
        for (0..16) |y| {
            for (0..256) |value| {
                reset(&cpu);

                cpu.registers[x] = @truncate(value);
                cpu.registers[y] = @truncate(value);
                try testTick(&cpu, @as(u8, 0x90) | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)));
                try std.testing.expect(cpu.ip == 0x202);
            }
        }
    }

    for (0..16) |x| {
        for (0..16) |y| {
            for (0..256) |value| {
                for (0..256) |value2| {

                    reset(&cpu);
                    cpu.registers[x] = @truncate(value);
                    cpu.registers[y] = @truncate(value2);
                    try testTick(&cpu, @as(u8, 0x90) | @as(u8, @truncate(x)), @as(u8, @truncate((y << 4) & 0xf0)));
                    if (x == y or value == value2) {
                        try std.testing.expect(cpu.ip == 0x202);
                    }
                    else {
                        try std.testing.expect(cpu.ip == 0x204);
                    }
                }
            }
        }
    }
}

test "ANNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for (0..512) |nnn| {
        reset(&cpu);

        try std.testing.expect(cpu.reg_i == 0);
        try testTick(&cpu, 0xA0 | @as(u8, @truncate((nnn >> 8) & 0x0f)), @truncate(nnn & 0xff));
        try std.testing.expect(cpu.reg_i == nnn);
    }
}

test "BNNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    for(0x200..0x400) |nnn| {
        for(0..128) |v0| {
            reset(&cpu);

            cpu.registers[0] = @truncate(v0);
            try testTick(&cpu, 0xB0 | @as(u8, @truncate((nnn >> 8) & 0x0f)), @truncate(nnn & 0xff));
            try std.testing.expect(cpu.ip == v0 + nnn);
        }
    }
}

test "CXNN" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    const buttons = [1]bool{false} ** 16;
    _ = buttons;

    var rnd_impl = std.Random.DefaultPrng.init(default_rnd_seed);
    var rnd = rnd_impl.random();

    for (0..16) |x| {
        for (0..256) |nn| {

            for (0..3) |_| {
                const rnd_val = rnd.int(u8);

                cpu.ip = start_ip;
                try testTick(&cpu, 0xC0 | @as(u8, @truncate(x)), @truncate(nn));
                try std.testing.expect(cpu.registers[x] == (rnd_val & nn));
            }
        }
    }
}

test "reset() restores initial state of CHIP8" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);

    const hash_before = std.hash.cityhash.CityHash32.hash(cpu.all_memory);

    try std.testing.expect(std.mem.allEqual(u8, cpu.video_ram, 0));
    try std.testing.expect(std.mem.allEqual(u8, cpu.registers, 0));
    try std.testing.expect(std.mem.allEqual(u32, cpu.subroutines, 0));
    try std.testing.expect(cpu.ip == start_ip);
    try std.testing.expect(cpu.reg_i == 0);
    try std.testing.expect(cpu.reg_delay_timer == 0);
    try std.testing.expect(cpu.reg_sound_timer == 0);
    try std.testing.expect(cpu.subroutines_count == 0);
    try std.testing.expect(cpu.total_ticks == 0);

    @memset(cpu.all_memory, 0xff);

    try std.testing.expect(std.mem.allEqual(u8, cpu.all_memory, 0xff));
    try std.testing.expect(std.mem.allEqual(u8, cpu.ram, 0xff));
    try std.testing.expect(std.mem.allEqual(u8, cpu.video_ram, 0xff));
    try std.testing.expect(std.mem.allEqual(u8, cpu.registers, 0xff));
    try std.testing.expect(std.mem.allEqual(u32, cpu.subroutines, 0xffffffff));
    try std.testing.expect(cpu.ip == start_ip);
    try std.testing.expect(cpu.reg_i == 0);
    try std.testing.expect(cpu.reg_delay_timer == 0);
    try std.testing.expect(cpu.reg_sound_timer == 0);
    try std.testing.expect(cpu.subroutines_count == 0);
    try std.testing.expect(cpu.total_ticks == 0);


    reset(&cpu);

    try std.testing.expect(std.mem.allEqual(u8, cpu.video_ram, 0));
    try std.testing.expect(std.mem.allEqual(u8, cpu.registers, 0));
    try std.testing.expect(std.mem.allEqual(u32, cpu.subroutines, 0));
    try std.testing.expect(cpu.ip == start_ip);
    try std.testing.expect(cpu.reg_i == 0);
    try std.testing.expect(cpu.reg_delay_timer == 0);
    try std.testing.expect(cpu.reg_sound_timer == 0);
    try std.testing.expect(cpu.subroutines_count == 0);
    try std.testing.expect(cpu.total_ticks == 0);

    const hash_after = std.hash.cityhash.CityHash32.hash(cpu.all_memory);
    try std.testing.expect(hash_before == hash_after);
}


// https://johnearnest.github.io/chip8Archive/play.html?p=outlaw
// Outlaw by JohnEarnest
const rom_sample = "E7Q4ODsbGxvf3tjY+HgYHAwAAHD4cGd8YGB4KOwYPhwYfpmZmVo8ZsMYPhwYfpmZmVo8JDYAAAYfDuY+BgYeFDcYfDgYfpmZmVo8ZsMYfDgYfpmZmVo8JGz//4BgBuCeAO5pAWAF4KFpAmAI4KFpA4vgewmK0HoFolvboQDu26F7AUkCev9JA3oBSgFpA0oeaQJLP2kASQAA7tuhTwAA7mkAAO4zAADuYwHAA0ABYwJAAmMDhYB1/4RwdAWiW9VBAO7VQXX/QwJ0/0MDdAFEAWMDRB5jAkUAYwBDAADu1UFPAADuYwAA7oHggtBgB+Chcf9gCeChcQFgBeChcv9gCOChcgFgAFHgYBhS0GAYTBhgDG8G76FgAEEAYQFBFWEUQgBiAUISYhGiEfwe3tyOEI0gjACiEfwe3twA7nH/AO5xAQDucv8A7nL/AO5yAQDucgEA7oAAAO4ipADuwByzPIGAgnAjXGAAUYBgGFJwYBhGGGAMQSNhJEE4YTdCAGIBQhJiEaI19h7YfIgQhyCGAKI19h7YfADu2HyiW9uhYCDwGPAV8AcwABOkE7Te3KJb1UETnm4FbQpsAGgzZwpmAGkAYwAA4KICYBxhCdAfollgAGEf0BJwCDBAE9SiEd7cojXYfCLoPwATrCNgPwATmKJbOQAifkkAIlwzACLCE+Q=";

test "CPU is deterministic" {
    var cpu = try init(std.testing.allocator);
    defer deinit(&cpu);
    var buttons = [1]bool{false} ** 16;
    @memset(&buttons, false);

    const rom = try std.testing.allocator.alloc(u8, try std.base64.standard.Decoder.calcSizeUpperBound(rom_sample.len));
    defer std.testing.allocator.free(rom);
    try std.base64.standard.Decoder.decode(rom, rom_sample);

    try loadRom(&cpu, rom);
    for (0..1000) |_| {
        try tick(&cpu, &buttons, .no_key_pressed);
    }

    const before_reset = try std.testing.allocator.dupe(u8, cpu.all_memory);
    defer std.testing.allocator.free(before_reset);

    reset(&cpu);

    try loadRom(&cpu, rom);
    for (0..1000) |_| {
        try tick(&cpu, &buttons, .no_key_pressed);
    }

    try std.testing.expect(std.mem.eql(u8, before_reset, cpu.all_memory));
}





fn testTick(cpu: *CPU, op0: u8, op1: u8) !void {
    cpu.ram[cpu.ip] = op0;
    cpu.ram[cpu.ip + 1] = op1;
    const buttons: [16]bool = [_]bool{false} ** 16;
    try tick(cpu, &buttons, .no_key_pressed);
}

