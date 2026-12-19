#ifndef GAMEPAD_P256_H
#define GAMEPAD_P256_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Constant-time reduction of 64-byte big-endian unsigned integer modulo P-256 curve order n.
void gamepad_p256_reduce64(const uint8_t in64[64], uint8_t out32[32]);

// Constant-time P-256 scalar multiplication: pt = x * pt (65-byte SEC1 uncompressed).
// Returns 1 on success, 0 if invalid point / identity.
int gamepad_p256_mul(uint8_t pt[65], const uint8_t x[32]);

// Constant-time P-256 dual scalar multiplication: A = x * A + y * B (or B == NULL for G).
// Returns 1 on success, 0 if invalid point / identity.
int gamepad_p256_muladd(uint8_t a[65], const uint8_t *b, const uint8_t x[32], const uint8_t y[32]);

// Constant-time byte comparison: returns 1 if equal, 0 otherwise.
int gamepad_ct_eq(const uint8_t *a, const uint8_t *b, size_t len);

#ifdef __cplusplus
}
#endif

#endif
