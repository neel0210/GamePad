#include "gamepad_p256.h"
#include "inner.h"

void gamepad_p256_reduce64(const uint8_t in64[64], uint8_t out32[32]) {
    size_t olen = 0;
    const unsigned char *ord = br_ec_p256_m31.order(BR_EC_secp256r1, &olen);
    uint32_t m[16] = {0};
    uint32_t x[16] = {0};
    br_i31_decode(m, ord, olen);
    br_i31_decode_reduce(x, in64, 64, m);
    br_i31_encode(out32, 32, x);
}

int gamepad_p256_mul(uint8_t pt[65], const uint8_t x[32]) {
    return (int)br_ec_p256_m31.mul(pt, 65, x, 32, BR_EC_secp256r1);
}

int gamepad_p256_muladd(uint8_t a[65], const uint8_t *b, const uint8_t x[32], const uint8_t y[32]) {
    return (int)br_ec_p256_m31.muladd(a, b, 65, x, 32, y, 32, BR_EC_secp256r1);
}

int gamepad_ct_eq(const uint8_t *a, const uint8_t *b, size_t len) {
    uint8_t diff = 0;
    for (size_t i = 0; i < len; i++) {
        diff |= a[i] ^ b[i];
    }
    return diff == 0;
}
