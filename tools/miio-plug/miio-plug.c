/*
 * miio-plug - minimal miIO client (local UDP) for chuangmi.plug.m3
 *
 * Protocol (matches python-miio):
 *   hello  : 21310020 ff*28
 *   packet : header16 || md5(header16 || token || ciphertext) || AES128CBC(json+"\0")
 *   key=md5(token), iv=md5(key||token), PKCS7 padding
 *
 * Build (OpenWrt musl aarch64):
 *   aarch64-openwrt-linux-musl-gcc -O2 -o miio-plug miio-plug.c \
 *       -I<sysroot>/usr/include -L<sysroot>/usr/lib -lcrypto
 *
 * Config file (default /etc/miio-plug.conf, mode 0600):
 *   IP=<plug ip>
 *   TOKEN=<32 hex>
 *   SRC=<iot bridge ip>   # optional bind source
 *   PORT=54321            # optional
 *   TIMEOUT=5             # optional
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <openssl/evp.h>

#define DEF_IP      ""
#define DEF_PORT    54321
#define DEF_TIMEOUT 5
#define DEF_CONF    "/etc/miio-plug.conf"

struct cfg {
    char ip[64];
    int  port;
    int  timeout;
    char src[64];
    unsigned char token[16];
    int  has_token;
};

static int g_verbose = 0;

static void die(const char *m) { fprintf(stderr, "miio-plug: %s\n", m); exit(2); }

static void hexdump(const char *tag, const unsigned char *p, size_t n)
{
    fprintf(stderr, "%s:", tag);
    for (size_t i = 0; i < n; i++) fprintf(stderr, "%02x", p[i]);
    fprintf(stderr, "\n");
}

static int hex2bin(const char *hex, unsigned char *out, size_t outlen)
{
    size_t n = strlen(hex);
    if (n != outlen * 2) return -1;
    for (size_t i = 0; i < outlen; i++) {
        unsigned int b;
        if (sscanf(hex + 2 * i, "%2x", &b) != 1) return -1;
        out[i] = (unsigned char)b;
    }
    return 0;
}

static int md5_buf(const unsigned char *data, size_t len, unsigned char out[16])
{
    unsigned int olen = 0;
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    if (!ctx) return -1;
    int ok = EVP_DigestInit_ex(ctx, EVP_md5(), NULL) == 1
          && EVP_DigestUpdate(ctx, data, len) == 1
          && EVP_DigestFinal_ex(ctx, out, &olen) == 1
          && olen == 16;
    EVP_MD_CTX_free(ctx);
    return ok ? 0 : -1;
}

static int aes_cbc_enc(const unsigned char key[16], const unsigned char iv[16],
                       const unsigned char *in, int inlen,
                       unsigned char *out, int *outlen)
{
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int len = 0, total = 0;
    if (!ctx) return -1;
    if (EVP_EncryptInit_ex(ctx, EVP_aes_128_cbc(), NULL, key, iv) != 1) goto err;
    if (EVP_EncryptUpdate(ctx, out, &len, in, inlen) != 1) goto err;
    total = len;
    if (EVP_EncryptFinal_ex(ctx, out + total, &len) != 1) goto err;
    total += len;
    EVP_CIPHER_CTX_free(ctx);
    *outlen = total;
    return 0;
err:
    EVP_CIPHER_CTX_free(ctx);
    return -1;
}

static int aes_cbc_dec(const unsigned char key[16], const unsigned char iv[16],
                       const unsigned char *in, int inlen,
                       unsigned char *out, int *outlen)
{
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int len = 0, total = 0;
    if (!ctx) return -1;
    if (EVP_DecryptInit_ex(ctx, EVP_aes_128_cbc(), NULL, key, iv) != 1) goto err;
    if (EVP_DecryptUpdate(ctx, out, &len, in, inlen) != 1) goto err;
    total = len;
    if (EVP_DecryptFinal_ex(ctx, out + total, &len) != 1) goto err;
    total += len;
    EVP_CIPHER_CTX_free(ctx);
    *outlen = total;
    return 0;
err:
    EVP_CIPHER_CTX_free(ctx);
    return -1;
}

static void rstrip(char *s)
{
    size_t n = strlen(s);
    while (n > 0 && (s[n-1] == '\n' || s[n-1] == '\r' || s[n-1] == ' ' || s[n-1] == '\t'))
        s[--n] = 0;
}

static int load_conf(const char *path, struct cfg *c)
{
    FILE *f = fopen(path, "r");
    if (!f) return -1;
    char line[256];
    while (fgets(line, sizeof(line), f)) {
        char *p = line, *eq;
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '#' || *p == 0) continue;
        eq = strchr(p, '=');
        if (!eq) continue;
        *eq = 0;
        char *k = p, *v = eq + 1;
        rstrip(k);
        while (*v == ' ' || *v == '\t') v++;
        rstrip(v);
        if (!strcmp(k, "IP")) { strncpy(c->ip, v, sizeof(c->ip) - 1); }
        else if (!strcmp(k, "PORT")) { c->port = atoi(v); }
        else if (!strcmp(k, "TIMEOUT")) { c->timeout = atoi(v); }
        else if (!strcmp(k, "SRC")) { strncpy(c->src, v, sizeof(c->src) - 1); }
        else if (!strcmp(k, "TOKEN")) { c->has_token = (hex2bin(v, c->token, 16) == 0); }
    }
    fclose(f);
    return 0;
}

static int handshake(int fd, struct sockaddr_in *dst,
                     unsigned char device_id[4], uint32_t *ts)
{
    unsigned char hello[32];
    memset(hello, 0xff, sizeof(hello));
    hello[0] = 0x21; hello[1] = 0x31; hello[2] = 0x00; hello[3] = 0x20;

    for (int i = 0; i < 3; i++) {
        if (sendto(fd, hello, sizeof(hello), 0,
                   (struct sockaddr *)dst, sizeof(*dst)) != (ssize_t)sizeof(hello))
            continue;
        unsigned char buf[1024];
        ssize_t n = recv(fd, buf, sizeof(buf), 0);
        if (n < 32) continue;
        if (buf[0] != 0x21 || buf[1] != 0x31) continue;
        memcpy(device_id, buf + 8, 4);
        *ts = ((uint32_t)buf[12] << 24) | ((uint32_t)buf[13] << 16)
            | ((uint32_t)buf[14] << 8) | (uint32_t)buf[15];
        if (g_verbose) {
            hexdump("hello resp", buf, (size_t)n);
            fprintf(stderr, "device_id:");
            for (int i = 0; i < 4; i++) fprintf(stderr, "%02x", device_id[i]);
            fprintf(stderr, " ts=%u\n", *ts);
        }
        return 0;
    }
    return -1;
}

static int send_cmd(int fd, struct sockaddr_in *dst, const struct cfg *c,
                    const unsigned char device_id[4], uint32_t ts,
                    const char *method, const char *params_json,
                    char *out, size_t outsz)
{
    char json[1024];
    snprintf(json, sizeof(json),
             "{\"id\": 1, \"method\": \"%s\", \"params\": %s}", method, params_json);

    unsigned char key[16], iv[16], ivbuf[32];
    if (md5_buf(c->token, 16, key) != 0) return -1;
    memcpy(ivbuf, key, 16);
    memcpy(ivbuf + 16, c->token, 16);
    if (md5_buf(ivbuf, 32, iv) != 0) return -1;

    size_t jlen = strlen(json);
    unsigned char plain[2048];
    memcpy(plain, json, jlen);
    plain[jlen] = 0;
    jlen++;

    unsigned char ct[2048];
    int ctlen = 0;
    if (aes_cbc_enc(key, iv, plain, (int)jlen, ct, &ctlen) != 0) return -1;

    unsigned char hdr[16];
    int total = 32 + ctlen;
    hdr[0] = 0x21; hdr[1] = 0x31;
    hdr[2] = (total >> 8) & 0xff; hdr[3] = total & 0xff;
    memset(hdr + 4, 0, 4);
    memcpy(hdr + 8, device_id, 4);
    uint32_t ts2 = ts + 1;
    hdr[12] = (ts2 >> 24) & 0xff; hdr[13] = (ts2 >> 16) & 0xff;
    hdr[14] = (ts2 >> 8) & 0xff;  hdr[15] = ts2 & 0xff;

    unsigned char tmp[4096], chk[16], pkt[4096];
    memcpy(tmp, hdr, 16);
    memcpy(tmp + 16, c->token, 16);
    memcpy(tmp + 32, ct, ctlen);
    if (md5_buf(tmp, 32 + ctlen, chk) != 0) return -1;

    memcpy(pkt, hdr, 16);
    memcpy(pkt + 16, chk, 16);
    memcpy(pkt + 32, ct, ctlen);
    if (g_verbose) {
        fprintf(stderr, "json=%s\nctlen=%d total=%d\n", json, ctlen, total);
        hexdump("tx", pkt, (size_t)total);
    }
    ssize_t sent = sendto(fd, pkt, total, 0, (struct sockaddr *)dst, sizeof(*dst));
    if (sent != total) return -1;

    unsigned char rbuf[4096];
    ssize_t n = recv(fd, rbuf, sizeof(rbuf), 0);
    if (n < 32) return -1;

    unsigned char rchk[16];
    memcpy(tmp, rbuf, 16);
    memcpy(tmp + 16, c->token, 16);
    memcpy(tmp + 32, rbuf + 32, (size_t)(n - 32));
    if (md5_buf(tmp, 32 + (size_t)(n - 32), rchk) != 0) return -1;
    if (memcmp(rchk, rbuf + 16, 16) != 0) {
        fprintf(stderr, "miio-plug: checksum mismatch (bad token?) n=%zd len_field=%u\n",
                n, (unsigned)(((unsigned)rbuf[2] << 8) | rbuf[3]));
        if (g_verbose) {
            hexdump("  hdr ", rbuf, 16);
            hexdump("  got ", rbuf + 16, 16);
            hexdump("  calc", rchk, 16);
            hexdump("  token", c->token, 16);
        }
        return -1;
    }

    unsigned char rplain[4096];
    int rlen = 0;
    if (aes_cbc_dec(key, iv, rbuf + 32, (int)(n - 32), rplain, &rlen) != 0) return -1;
    while (rlen > 0 && rplain[rlen - 1] == 0) rlen--;
    if ((size_t)rlen >= outsz) rlen = (int)outsz - 1;
    memcpy(out, rplain, (size_t)rlen);
    out[rlen] = 0;
    return 0;
}

static int do_cmd(int fd, struct sockaddr_in *dst, const struct cfg *c,
                  const char *method, const char *params,
                  char *out, size_t outsz)
{
    unsigned char did[4];
    uint32_t ts = 0;
    if (handshake(fd, dst, did, &ts) != 0) {
        fprintf(stderr, "miio-plug: no handshake response from %s:%d\n",
                c->ip, c->port);
        return -1;
    }
    return send_cmd(fd, dst, c, did, ts, method, params, out, outsz);
}

static void usage(const char *p)
{
    fprintf(stderr,
        "usage: %s [-c conf] [-i ip] [-t token] [-s src] [-p port] [-T sec] <cmd> [arg]\n"
        "commands: info | get | on | off | cycle [seconds] | raw <method> [params-json]\n"
        "default conf: %s\n", p, DEF_CONF);
}

int main(int argc, char **argv)
{
    struct cfg c;
    memset(&c, 0, sizeof(c));
    strcpy(c.ip, DEF_IP);
    c.port = DEF_PORT;
    c.timeout = DEF_TIMEOUT;
    c.src[0] = 0;

    const char *conf = DEF_CONF;
    /* pre-scan -c so file values can be overridden by explicit args */
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-c") && i + 1 < argc) { conf = argv[i + 1]; }
    }
    load_conf(conf, &c);

    int opt;
    while ((opt = getopt(argc, argv, "c:i:t:s:p:T:vh")) != -1) {
        switch (opt) {
        case 'c': break;
        case 'v': g_verbose = 1; break;
        case 'i': strncpy(c.ip, optarg, sizeof(c.ip) - 1); break;
        case 't': c.has_token = (hex2bin(optarg, c.token, 16) == 0); break;
        case 's': strncpy(c.src, optarg, sizeof(c.src) - 1); break;
        case 'p': c.port = atoi(optarg); break;
        case 'T': c.timeout = atoi(optarg); break;
        case 'h': usage(argv[0]); return 0;
        default: usage(argv[0]); return 2;
        }
    }

    if (optind >= argc) { usage(argv[0]); return 2; }
    if (!c.has_token) die("no token (config TOKEN= or -t)");

    const char *cmd = argv[optind];
    const char *method = NULL, *params = "[]";
    int cycle = 0, cycle_sec = 30;

    if (!strcmp(cmd, "info")) { method = "miIO.info"; }
    else if (!strcmp(cmd, "get")) { method = "get_prop"; params = "[\"power\"]"; }
    else if (!strcmp(cmd, "on")) { method = "set_power"; params = "[\"on\"]"; }
    else if (!strcmp(cmd, "off")) { method = "set_power"; params = "[\"off\"]"; }
    else if (!strcmp(cmd, "cycle")) {
        cycle = 1;
        if (optind + 1 < argc) cycle_sec = atoi(argv[optind + 1]);
        if (cycle_sec < 1) cycle_sec = 30;
    }
    else if (!strcmp(cmd, "raw")) {
        if (optind + 1 >= argc) die("raw needs a method");
        method = argv[optind + 1];
        if (optind + 2 < argc) params = argv[optind + 2];
    }
    else { usage(argv[0]); return 2; }

    if (!c.ip[0]) die("no IP (config IP= or -i)");

    struct sockaddr_in dst;
    memset(&dst, 0, sizeof(dst));
    dst.sin_family = AF_INET;
    dst.sin_port = htons((uint16_t)c.port);
    if (inet_pton(AF_INET, c.ip, &dst.sin_addr) != 1) die("bad IP");

    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) die("socket");

    if (c.src[0]) {
        struct sockaddr_in sa;
        memset(&sa, 0, sizeof(sa));
        sa.sin_family = AF_INET;
        if (inet_pton(AF_INET, c.src, &sa.sin_addr) != 1) die("bad SRC");
        if (bind(fd, (struct sockaddr *)&sa, sizeof(sa)) != 0) {
            perror("bind");
            return 2;
        }
    }

    struct timeval tv;
    tv.tv_sec = c.timeout;
    tv.tv_usec = 0;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    char out[4096];

    if (cycle) {
        fprintf(stderr, "off...\n");
        if (do_cmd(fd, &dst, &c, "set_power", "[\"off\"]", out, sizeof(out)) != 0) return 1;
        printf("off: %s\n", out);
        fprintf(stderr, "sleep %ds...\n", cycle_sec);
        sleep(cycle_sec);
        fprintf(stderr, "on...\n");
        if (do_cmd(fd, &dst, &c, "set_power", "[\"on\"]", out, sizeof(out)) != 0) return 1;
        printf("on: %s\n", out);
        return 0;
    }

    if (do_cmd(fd, &dst, &c, method, params, out, sizeof(out)) != 0) return 1;
    printf("%s\n", out);
    return 0;
}
