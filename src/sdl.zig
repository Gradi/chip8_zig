const std = @import("std");

const csdl = @cImport({
    @cInclude("SDL3/SDL.h");
});

const cstr = @cImport({
    @cInclude("string.h");
});


var error_msg_buffer: [128:0]u8 = undefined;

pub fn Error(comptime T: type) type {
    return union(enum) {
        ok: T,
        notok: [:0]const u8,

        pub fn unwrap(self: *const @This()) T {
            switch(self.*) {
                .ok => |value| { return value; },
                .notok => |msg| { @panic(msg); }
            }
        }
    };
}


pub fn SDL_GetError() [:0] const u8 {
    const msg = csdl.SDL_GetError();
    if (msg == null) return &.{};

    const length = cstr.strlen(msg);
    if (length == 0) return &.{};

    @memset(&error_msg_buffer, 0);
    _ = cstr.strncpy_s(&error_msg_buffer, error_msg_buffer.len, msg, length);
    return &error_msg_buffer;
}


pub fn SDL_Init() Error(void) {
    if(!csdl.SDL_Init(csdl.SDL_INIT_AUDIO | csdl.SDL_INIT_VIDEO | csdl.SDL_INIT_JOYSTICK | csdl.SDL_INIT_EVENTS)) {
        return .{.notok = SDL_GetError()};
    }

    return .ok;
}

pub fn SDL_Quit() void {
    csdl.SDL_Quit();
}


// ***** Window *****

pub const Window = struct {
    freed: bool,

    window: *csdl.SDL_Window,
    width: i32,
    height: i32,

    pub fn deinit(self: *Window) void {
        if (!self.freed) {
            self.freed = true;
            csdl.SDL_DestroyWindow(self.window);
        }
    }

    pub fn updateSize(self: *Window) void {
        var width: i32 = 0;
        var height: i32 = 0;
        if (!csdl.SDL_GetWindowSize(self.window, &width, &height)) @panic(SDL_GetError());

        self.width = width;
        self.height = height;
    }
};


pub fn SDL_CreateWindow(title: [:0]const u8, width: i32, height: i32, flags: u64) Error(Window) {
    const window = csdl.SDL_CreateWindow(title, width, height, flags);
    if (window == null) {
        return .{ .notok = SDL_GetError() };
    }

    return .{
        .ok = .{
            .freed = false,
            .window = @ptrCast(window),
            .width = width,
            .height = height
        }
    };
}

// ***** RGBColor *****

pub const RGBColor = packed struct {
    r: u8,
    g: u8,
    b: u8,

    pub fn new(r: u8, g: u8, b: u8) RGBColor {
        return .{ .r=r, .g=g, .b=b };
    }

    pub const Red = new(255,0,0);
    pub const Green = new(0,255,0);
    pub const Blue = new(0,0,255);
    pub const White = new(255,255,255);
    pub const Black = new(0,0,0);
};


test "RGBColor occupies 4 bytes" {
    try std.testing.expect(@sizeOf(RGBColor) == 4);
}

// ***** Rectangle *****

pub const Rectangle = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,

    pub fn fillToSDL(self: *const Rectangle, destination: *csdl.SDL_FRect) void {
        destination.x = @floatFromInt(self.x);
        destination.y = @floatFromInt(self.y);
        destination.w = @floatFromInt(self.width);
        destination.h = @floatFromInt(self.height);
    }
};

// ***** Renderer *****

pub const Renderer = struct {
    freed: bool,

    renderer: *csdl.SDL_Renderer,


    pub fn deinit(self: *Renderer) void {
        if (!self.freed) {
            self.freed = true;
            csdl.SDL_DestroyRenderer(self.renderer);
        }
    }

    pub fn setColor(self: *const Renderer, color: RGBColor) void {
        if (!csdl.SDL_SetRenderDrawColor(self.renderer, color.r, color.g, color.b, 1)) @panic(SDL_GetError());
    }

    pub fn clear(self: *const Renderer) void {
        if(!csdl.SDL_RenderClear(self.renderer)) @panic(SDL_GetError());
    }

    pub fn present(self: *const Renderer) void {
        if (!csdl.SDL_RenderPresent(self.renderer)) @panic(SDL_GetError());
    }

    pub fn renderTexture(self: *const Renderer, texture: *const Texture, source: ?*const Rectangle, dest: ?*const Rectangle) void {
        var c_source_rect: csdl.SDL_FRect = undefined;
        var c_source_rect_ptr: ?*csdl.SDL_FRect = null;
        var c_dest_rect: csdl.SDL_FRect = undefined;
        var c_dest_rect_ptr: ?*csdl.SDL_FRect = null;

        if (source) |source_rect| {
            source_rect.fillToSDL(&c_source_rect);
            c_source_rect_ptr = &c_source_rect;
        }
        if (dest) |dest_rect| {
            dest_rect.fillToSDL(&c_dest_rect);
            c_dest_rect_ptr = &c_dest_rect;
        }

        if (!csdl.SDL_RenderTexture(self.renderer, texture.texture, c_source_rect_ptr, c_dest_rect_ptr))
            @panic(SDL_GetError());
    }
};

pub fn SDL_CreateRenderer(window: *const Window) Error(Renderer) {
    const renderer = csdl.SDL_CreateRenderer(window.window, null);
    if (renderer == null) {
        return .{ .notok = SDL_GetError() };
    }

    return .{
        .ok = .{
            .renderer = @ptrCast(renderer),
            .freed = false
        }
    };
}


// ***** Texture *****

pub const Texture = struct {
    freed: bool,

    texture: *csdl.SDL_Texture,
    width: i32,
    height: i32,

    pixels: ?*void,
    pitch: i32,

    const bytes_per_pixel = 3;

    pub fn deinit(self: *Texture) void {
        if (!self.freed) {
            self.freed = true;
            csdl.SDL_DestroyTexture(self.texture);
        }
    }

    pub fn lock(self: *Texture) void {
        if (!csdl.SDL_LockTexture(self.texture, null, &self.pixels, &self.pitch))
            @panic(SDL_GetError());
    }

    pub fn unlock(self: *Texture) void {
        if (self.pixels != null) {
            self.pixels = null;
            self.pitch = 0;
            csdl.SDL_UnlockTexture(self.texture);
        }
    }

    pub fn setPixel(self: *const Texture, x: i32, y: i32, color: RGBColor) void {
        if (self.pixels == null) @panic("Texture is not locked. Call '.lock()' before changing pixels.");
        if (x < 0 or x >= self.width) return;
        if (y < 0 or y >= self.height) return;

        const pixels: [*]u8 = @ptrCast(self.pixels);
        const index: i32 = (y * self.pitch) + (x * bytes_per_pixel);
        pixels[@intCast(index)] = color.r;
        pixels[@intCast(index+1)] = color.g;
        pixels[@intCast(index+2)] = color.b;
    }

    pub fn clear(self: *const Texture, color: RGBColor) void {
        for (0 .. self.y) |y| {
            for(0 .. self.x) |x| {
                self.setPixel(x, y, color);
            }
        }
    }
};

pub fn SDL_CreateTexture(renderer: *const Renderer, width: i32, height: i32) Error(Texture) {
    const texture = csdl.SDL_CreateTexture(renderer.renderer, csdl.SDL_PIXELFORMAT_RGB24, csdl.SDL_TEXTUREACCESS_STREAMING, width, height);
    if (texture == null) return .{ .notok = SDL_GetError() };

    if (!csdl.SDL_SetTextureScaleMode(texture, csdl.SDL_SCALEMODE_NEAREST)) @panic(SDL_GetError());

    return .{
        .ok = .{
            .freed = false,
            .texture = @ptrCast(texture),
            .width = width,
            .height = height,
            .pixels = null,
            .pitch = 0
        }
    };
}


// ***** Stopwatch ****

pub const HertzTimer = struct {
    hertz: u64,
    start: u64,
    interval: u64,

    pub fn init(hertz: u64, now: u64) HertzTimer {
        return .{
            .hertz = hertz,
            .start = now,
            .interval = 1000 / hertz,
        };
    }

    pub fn updateMayTick(self: *HertzTimer, now: u64) bool {
        const elapsed = (now - self.start);
        if (elapsed >= self.interval) {
            self.start = now;
            return true;
        }

        return false;
    }
};
