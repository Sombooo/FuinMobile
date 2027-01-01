#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "argon2.h"
#include "encoding.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    char encoded[513];
    size_t copy_len = size < 512 ? size : 512;
    if (data != NULL && copy_len > 0) {
        memcpy(encoded, data, copy_len);
    }
    encoded[copy_len] = '\0';

    /* 1. Exercise PHC encoded string parser with arbitrary untrusted bytes */
    uint8_t salt[64];
    uint8_t out[64];
    uint8_t pwd[64];
    memset(salt, 0, sizeof(salt));
    memset(out, 0, sizeof(out));
    memset(pwd, 'a', 8);

    argon2_context decode_ctx;
    memset(&decode_ctx, 0, sizeof(decode_ctx));
    decode_ctx.salt = salt;
    decode_ctx.saltlen = sizeof(salt);
    decode_ctx.out = out;
    decode_ctx.outlen = sizeof(out);
    decode_ctx.pwd = pwd;
    decode_ctx.pwdlen = 8;

    int dec_rc = decode_string(&decode_ctx, encoded, Argon2_id);
    if (dec_rc == ARGON2_OK) {
        char reencoded[512];
        memset(reencoded, 0, sizeof(reencoded));
        (void)encode_string(reencoded, sizeof(reencoded), &decode_ctx, Argon2_id);
    }

    /* 2. Exercise bounded Argon2id hashing + encode/decode round-trip */
    if (data != NULL && size >= 16) {
        size_t salt_len = 8 + (data[0] % 25); /* [8, 32] */
        if (salt_len > size) {
            salt_len = 8;
        }
        size_t pwd_len = size - salt_len;
        if (pwd_len > 64) {
            pwd_len = 64;
        }

        uint8_t hash_out[32];
        memset(hash_out, 0, sizeof(hash_out));
        uint8_t salt_in[32];
        uint8_t pwd_in[64];
        memcpy(salt_in, data, salt_len);
        if (pwd_len > 0) {
            memcpy(pwd_in, data + salt_len, pwd_len);
        }

        int hash_rc = argon2id_hash_raw(
            1, 8, 1,
            pwd_in, pwd_len,
            salt_in, salt_len,
            hash_out, sizeof(hash_out)
        );
        if (hash_rc == ARGON2_OK) {
            argon2_context enc_ctx;
            memset(&enc_ctx, 0, sizeof(enc_ctx));
            enc_ctx.out = hash_out;
            enc_ctx.outlen = sizeof(hash_out);
            enc_ctx.salt = salt_in;
            enc_ctx.saltlen = (uint32_t)salt_len;
            enc_ctx.t_cost = 1;
            enc_ctx.m_cost = 8;
            enc_ctx.lanes = 1;
            enc_ctx.threads = 1;
            enc_ctx.version = ARGON2_VERSION_NUMBER;

            char out_encoded[512];
            memset(out_encoded, 0, sizeof(out_encoded));
            if (encode_string(out_encoded, sizeof(out_encoded), &enc_ctx, Argon2_id) == ARGON2_OK) {
                argon2_context verify_ctx;
                uint8_t v_salt[64];
                uint8_t v_out[64];
                memset(&verify_ctx, 0, sizeof(verify_ctx));
                verify_ctx.salt = v_salt;
                verify_ctx.saltlen = sizeof(v_salt);
                verify_ctx.out = v_out;
                verify_ctx.outlen = sizeof(v_out);
                verify_ctx.pwd = pwd_in;
                verify_ctx.pwdlen = (uint32_t)pwd_len;
                (void)decode_string(&verify_ctx, out_encoded, Argon2_id);
            }
        }
    }

    return 0;
}

#ifdef FUIN_FUZZ_STANDALONE
int main(void) {
    const char *corpus[] = {
        "",
        "$argon2id$",
        "$argon2id$v=19$m=8,t=1,p=1$c29tZXNhbHQ$RdescudvJCsgt3ub+b+dWRWJTmaaJObG",
        "$argon2id$v=99$m=999999999,t=999,p=999$AAAA$BBBB",
        "$argon2i$v=19$m=65536,t=3,p=1$////////$////////",
        "$argon2id$v=19$m=0,t=0,p=0$$",
        "not-an-argon2-hash\x01\x02\x03",
        "$argon2id$v=19$m=16,t=1,p=1$MTIzNDU2Nzg$MTIzNDU2NzgxMjM0NTY3OA",
    };

    for (size_t i = 0; i < sizeof(corpus) / sizeof(corpus[0]); i++) {
        const uint8_t *ptr = (const uint8_t *)corpus[i];
        LLVMFuzzerTestOneInput(ptr, strlen(corpus[i]));
    }

    uint8_t raw[128];
    for (size_t i = 0; i < sizeof(raw); i++) {
        raw[i] = (uint8_t)(i * 37u + 13u);
    }
    LLVMFuzzerTestOneInput(raw, 0);
    LLVMFuzzerTestOneInput(raw, 1);
    LLVMFuzzerTestOneInput(raw, 16);
    LLVMFuzzerTestOneInput(raw, 64);
    LLVMFuzzerTestOneInput(raw, sizeof(raw));

    /* Oversized input boundary test */
    uint8_t big[600];
    memset(big, 'A', sizeof(big));
    LLVMFuzzerTestOneInput(big, sizeof(big));

    printf("Argon2 standalone fuzz smoke passed.\n");
    return 0;
}
#endif
