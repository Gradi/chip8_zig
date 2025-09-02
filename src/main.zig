const std = @import("std");
const heap = std.heap;
const log = std.log;


const chip8 = @import("chip8.zig");
const sdl = @import("sdl.zig");
const csdl = @cImport({
    @cInclude("SDL3/SDL.h");
});
const cstr = @cImport({
    @cInclude("string.h");
});


test {
    _ = @import("chip8.zig");
    _ = @import("sdl.zig");
}

const alloc = std.heap.c_allocator;
const pixel_on_color = sdl.RGBColor{
    .r = 255,
    .g = 126,
    .b = 45
};
const pixel_off_color = sdl.RGBColor{
    .r = 0x2B,
    .g = 0x19,
    .b = 0x3D
};

const App = struct {
    quit_required: bool,

    window: sdl.Window,
    renderer: sdl.Renderer,
    chip8_display_texture: sdl.Texture,

    chip8: chip8.CPU,
    chip8_rom: ?[]const u8,
    chip8_buttons: [chip8.max_buttons_count]bool,
    chip8_key_event: chip8.KeyPressed,
    chip8_error: ?chip8.Error,
    chip8_timer: sdl.HertzTimer,

     fn init(self: *App, window_width: i32, window_height: i32) !void {
        self.quit_required = false;

        sdl.SDL_Init().unwrap();
        log.info("SDL_Init()", .{});

        self.window = sdl.SDL_CreateWindow("CHIP8 Zig", window_width, window_height, csdl.SDL_WINDOW_RESIZABLE).unwrap();
        log.info("SDL_CreateWindow()", .{});

        self.renderer = sdl.SDL_CreateRenderer(&self.window).unwrap();
        log.info("SDL_CreateRenderer()", .{});

        self.chip8_display_texture = sdl.SDL_CreateTexture(&self.renderer, chip8.max_display_width_pixels, chip8.max_display_height_pixels).unwrap();
        log.info("SDL_CreateTexture(w: {0d}, h: {1d})", .{chip8.max_display_width_pixels, chip8.max_display_height_pixels});

        self.chip8 = try chip8.init(alloc);
        log.info("CHIP8 CPU init", .{});
        self.chip8_rom = null;
        @memset(&self.chip8_buttons, false);
        self.chip8_key_event = .no_key_pressed;
        self.chip8_error = null;

        self.chip8_timer = sdl.HertzTimer.init(60, csdl.SDL_GetTicks());
     }

    fn deinit(self: *App) void {
        log.info("SDL_DestroyTexture()", .{});
        self.chip8_display_texture.deinit();

        log.info("SDL_DestoyRenderer()", .{});
        self.renderer.deinit();

        log.info("SDL_WindowDestroy()", .{});
        self.window.deinit();

        log.info("SDL_Quit()", .{});
        sdl.SDL_Quit();

        log.info("CHIP8 CPU deinit", .{});
        chip8.deinit(&self.chip8);
        if (self.chip8_rom) |rom| {
            alloc.free(rom);
        }
    }

    fn preLoop(self: *App) void {
        self.chip8_key_event = .no_key_pressed;
    }

    fn handleSDLEvent(self: *App, event: *const csdl.SDL_Event) void {
        switch (event.@"type") {
            csdl.SDL_EVENT_QUIT,
            csdl.SDL_EVENT_TERMINATING =>
                self.quit_required = true,


            csdl.SDL_EVENT_WINDOW_RESIZED =>
                self.window.updateSize(),


            csdl.SDL_EVENT_KEY_DOWN,
            csdl.SDL_EVENT_KEY_UP =>
                self.handleKeyEvent(&event.key),


            csdl.SDL_EVENT_DROP_FILE =>
                self.handleDropFile(&event.drop),

            else => {}
        }
    }

    fn handleKeyEvent(self: *App, key: *const csdl.SDL_KeyboardEvent) void {
        const is_down = key.@"type" == csdl.SDL_EVENT_KEY_DOWN;

        var key_index: ?u8 = null;

        if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_ESCAPE, 0)) {
            self.quit_required = true;
        }

        else if (isKey(key, .up, csdl.SDL_SCANCODE_R, 0)) {
            self.resetCPU();
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_0, 0)) {
            self.chip8_buttons[0] = is_down;
            key_index = 0;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_1, 0)) {
            self.chip8_buttons[1] = is_down;
            key_index = 1;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_2, 0)) {
            self.chip8_buttons[2] = is_down;
            key_index = 2;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_3, 0)) {
            self.chip8_buttons[3] = is_down;
            key_index = 3;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_4, 0)) {
            self.chip8_buttons[4] = is_down;
            key_index = 4;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_5, 0)) {
            self.chip8_buttons[5] = is_down;
            key_index = 5;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_6, 0)) {
            self.chip8_buttons[6] = is_down;
            key_index = 6;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_7, 0)) {
            self.chip8_buttons[7] = is_down;
            key_index = 7;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_8, 0)) {
            self.chip8_buttons[8] = is_down;
            key_index = 8;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_KP_9, 0)) {
            self.chip8_buttons[9] = is_down;
            key_index = 9;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_A, 0)) {
            self.chip8_buttons[0xA] = is_down;
            key_index = 0xA;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_B, 0)) {
            self.chip8_buttons[0xB] = is_down;
            key_index = 0xB;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_C, 0)) {
            self.chip8_buttons[0xC] = is_down;
            key_index = 0xC;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_D, 0)) {
            self.chip8_buttons[0xD] = is_down;
            key_index = 0xD;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_E, 0)) {
            self.chip8_buttons[0xE] = is_down;
            key_index = 0xE;
        }

        else if (isKeyAnyStatus(key, csdl.SDL_SCANCODE_F, 0)) {
            self.chip8_buttons[0xF] = is_down;
            key_index = 0xF;
        }

        if (key_index != null and is_down) {
            self.chip8_key_event = .{
                .key_pressed = key_index orelse unreachable
            };
        }
    }

    fn drawChip8Texture(self: *App) void {
        self.chip8_display_texture.lock();
        defer self.chip8_display_texture.unlock();

        for (0 .. chip8.max_display_height_pixels) |y| {
            for (0 .. chip8.max_display_width_pixels) |x| {
                const pixel = chip8.getXYPixel(&self.chip8, @truncate(x), @truncate(y));
                const color = if (pixel == 0) pixel_off_color else pixel_on_color;

                const xx: isize = @bitCast(x);
                const yy: isize = @bitCast(y);
                self.chip8_display_texture.setPixel(@truncate(xx), @truncate(yy), color);
            }
        }
    }

    fn handleDropFile(self: *App, event: *const csdl.SDL_DropEvent) void {
        if (event.data == null) {
            log.warn("SDL_DropEvent: data is null", .{});
            return;
        }
        const length = cstr.strlen(event.data);
        if (length == 0) {
            log.warn("SDL_DropEvent: strlen(data) == 0", .{});
            return;
        }

        const path_slice: [:0]const u8 = event.data[0..length :0];
        const new_rom = readAllFile(path_slice) catch |err| {
            log.warn("Error reading ROM at {0s}: {1t}.", .{path_slice, err});
            return;
        };

        if (self.chip8_rom) |current_rom| {
            alloc.free(current_rom);
            self.chip8_rom = null;
        }

        self.chip8_rom = new_rom;
        self.resetCPU();
        log.info("Loaded new ROM {0s} of {1Bi:.3} size.", .{path_slice, new_rom.len});
    }

    fn tickCPU(self: *App) void {
        if (self.chip8_rom == null) return;
        if (self.chip8_error != null) return;

        if (self.chip8_timer.updateMayTick(csdl.SDL_GetTicks())) {
            chip8.tickTimer(&self.chip8);
        }

        chip8.tick(&self.chip8, &self.chip8_buttons, self.chip8_key_event) catch |err| {
            if (err == chip8.Error.ExpectKeyPress) return;

            log.warn("CPU tick error: {0t}.", .{err});
            self.chip8_error = err;
            return;
        };
    }

    fn resetCPU(self: *App) void {
        chip8.reset(&self.chip8);
        self.chip8_error = null;
        if (self.chip8_rom) |rom| {
            chip8.loadRom(&self.chip8, rom) catch |err| {
                log.warn("Error loading ROM of {0Bi:.3} size: {1t}.", .{rom.len, err});
                chip8.reset(&self.chip8);
            };
        }
        log.info("Reset.", .{});
    }
};


pub fn main() !u8 {
    var app: App = undefined;
    try app.init(1000, 500);
    defer app.deinit();

    var event: csdl.SDL_Event = undefined;

    mainloop: while (true) {

        app.preLoop();

        while (csdl.SDL_PollEvent(&event)) {
            app.handleSDLEvent(&event);
            if (app.quit_required) break :mainloop;
        }

        app.tickCPU();

        app.drawChip8Texture();
        app.renderer.setColor(sdl.RGBColor.Black);
        app.renderer.clear();
        app.renderer.renderTexture(&app.chip8_display_texture, null, null);
        app.renderer.present();

        csdl.SDL_Delay(1000 / 240);
    }

    std.log.info("Main loop done.", .{});
    return 0;
}


fn readAllFile(path: []const u8) ![]u8 {
    const file = try std.fs.cwd().openFile(path, .{
        .mode = .read_only
    });
    defer file.close();

    const reader_buffer = try alloc.alloc(u8, 8192);
    defer alloc.free(reader_buffer);

    var reader = file.reader(reader_buffer);
    var buffer = try alloc.alloc(u8, 8192);
    defer alloc.free(buffer);

    var result = try std.ArrayList(u8).initCapacity(alloc, 8192);
    defer result.deinit(alloc);

    var read_result = reader.read(buffer);
    while (read_result) |read_bytes_count| {
        try result.appendSlice(heap.c_allocator, buffer[0..read_bytes_count]);
        read_result = reader.read(buffer);
    } else |err| {
        switch (err) {
            error.EndOfStream => {},
            else => return err
        }
    }

    return try result.toOwnedSlice(heap.c_allocator);
}


const KeyStatus = enum {
    up,
    down
};

fn isKey(key: *const csdl.SDL_KeyboardEvent, status: KeyStatus, scancode: csdl.SDL_Scancode, mod: csdl.SDL_Keymod) bool {

    if (key.@"type" == csdl.SDL_EVENT_KEY_DOWN and status != .down) return false;
    if (key.@"type" == csdl.SDL_EVENT_KEY_UP and status != .up) return false;

    if (key.scancode != scancode) return false;


    if ((key.mod & mod) != mod) return false;

    return true;
}

fn isKeyAnyStatus(key: *const csdl.SDL_KeyboardEvent, scancode: csdl.SDL_Scancode, mod: csdl.SDL_Keymod) bool {
    return isKey(key, .down, scancode, mod) or isKey(key, .up, scancode, mod);
}

fn getRandomColor(rnd: *std.Random) sdl.RGBColor {
    const rnd_int: u32 = rnd.int(u32);
    const color = sdl.RGBColor{
        .r = @truncate((rnd_int >> 0) & 0xff),
        .g = @truncate((rnd_int >> 8) & 0xff),
        .b = @truncate((rnd_int >> 16) & 0xff)
    };
    return color;
}
