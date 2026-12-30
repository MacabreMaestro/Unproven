#include "gdext/singletons/unp_info.h"

#include "core/common/version.h"

#include <godot_cpp/core/class_db.hpp>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

#include <cstring>

namespace unp::gdext {

void UnpInfo::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_version"), &UnpInfo::get_version);
	ClassDB::bind_method(D_METHOD("get_jolt_version"), &UnpInfo::get_jolt_version);
	ClassDB::bind_method(D_METHOD("get_build_type"), &UnpInfo::get_build_type);
	ClassDB::bind_method(D_METHOD("is_double_precision"), &UnpInfo::is_double_precision);
	ClassDB::bind_method(D_METHOD("copy_picture", "image", "png", "window"), &UnpInfo::copy_picture);
}

String UnpInfo::get_version() const { return String(unp::version()); }

String UnpInfo::get_jolt_version() const { return String(unp::jolt_version().c_str()); }

String UnpInfo::get_build_type() const {
#if !defined(DEBUG_ENABLED)
	return "release";
#elif defined(NDEBUG)
	return "dev";
#else
	return "debug";
#endif
}

bool UnpInfo::is_double_precision() const { return unp::is_double_precision(); }

bool UnpInfo::copy_picture(const Ref<Image> &image, const PackedByteArray &png, int64_t window) const {
#ifdef _WIN32
	ERR_FAIL_COND_V(image.is_null() || image->get_format() != Image::FORMAT_RGB8 || image->is_empty(), false);
	// As every program reads it: rows from the bottom up, blue first, each filled up to four bytes.
	const int width = image->get_width();
	const int height = image->get_height();
	const std::size_t row = (std::size_t(width) * 3 + 3) / 4 * 4;
	HGLOBAL plain = GlobalAlloc(GMEM_MOVEABLE, sizeof(BITMAPINFOHEADER) + row * height);
	if (!plain) {
		return false;
	}
	auto *out = static_cast<std::uint8_t *>(GlobalLock(plain));
	BITMAPINFOHEADER header = {};
	header.biSize = sizeof(header);
	header.biWidth = width;
	header.biHeight = height;
	header.biPlanes = 1;
	header.biBitCount = 24;
	header.biCompression = BI_RGB;
	header.biSizeImage = DWORD(row * height);
	std::memcpy(out, &header, sizeof(header));
	out += sizeof(header);
	const PackedByteArray pixels = image->get_data();
	const std::uint8_t *in = pixels.ptr();
	for (int y = 0; y < height; ++y) {
		const std::uint8_t *from = in + std::size_t(height - 1 - y) * width * 3;
		std::uint8_t *to = out + std::size_t(y) * row;
		for (int x = 0; x < width; ++x, from += 3, to += 3) {
			to[0] = from[2];
			to[1] = from[1];
			to[2] = from[0];
		}
		std::memset(to, 0, row - std::size_t(width) * 3);
	}
	GlobalUnlock(plain);
	bool open = false;
	for (int tries = 0; tries < 5 && !open; ++tries) { // another program may just be looking at it
		open = OpenClipboard(reinterpret_cast<HWND>(window)) != 0;
		if (!open) {
			Sleep(5);
		}
	}
	if (!open) {
		GlobalFree(plain);
		return false;
	}
	EmptyClipboard();
	const bool done = SetClipboardData(CF_DIB, plain) != nullptr; // the clipboard owns it now
	if (!done) {
		GlobalFree(plain);
	}
	// And the file as it is, for programs that know it.
	if (done && !png.is_empty()) {
		if (HGLOBAL file = GlobalAlloc(GMEM_MOVEABLE, SIZE_T(png.size()))) {
			std::memcpy(GlobalLock(file), png.ptr(), std::size_t(png.size()));
			GlobalUnlock(file);
			if (!SetClipboardData(RegisterClipboardFormatW(L"PNG"), file)) {
				GlobalFree(file);
			}
		}
	}
	CloseClipboard();
	return done;
#else
	(void)image;
	(void)png;
	(void)window;
	return false;
#endif
}

} // namespace unp::gdext
