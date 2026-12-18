package com.yuncan.clashctl;

import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.security.interfaces.RSAPrivateCrtKey;
import java.security.interfaces.RSAPublicKey;
import java.util.Calendar;

/**
 * 用给定 RSA 密钥生成一张最小化的自签名 X.509 证书（手写 DER，不依赖第三方库）。
 * 仅用于 adb 配对时 TLS 握手的客户端证书，对端不校验证书链。
 */
final class SelfSignedCert {

    private static final String DN = "clashctl";

    private SelfSignedCert() {}

    static Certificate create(RSAPrivateCrtKey priv, RSAPublicKey pub) throws Exception {
        byte[] pubDer = encodeRsaPublicKey(pub);
        byte[] rsaAlg = seq(oid("1.2.840.113549.1.1.1"), nul());
        byte[] signAlg = seq(oid("1.2.840.113549.1.1.11"), nul());
        // Name ::= SEQUENCE OF RelativeDistinguishedName (SET OF AttributeTypeAndValue)
        byte[] name = seq(setOf(seq(oid("2.5.4.3"), utf8(DN))));

        Calendar now = Calendar.getInstance();
        Calendar until = (Calendar) now.clone();
        until.set(2045, Calendar.JANUARY, 1);
        byte[] validity = seq(utc(now), utc(until));

        byte[] tbs = seq(
                tlv(0xA0, integer(BigInteger.valueOf(2))), // [0] EXPLICIT version v3
                integer(new BigInteger(63, new SecureRandom()).add(BigInteger.ONE)),
                signAlg,
                name,
                validity,
                name,
                seq(rsaAlg, bitString(pubDer)));

        Signature signer = Signature.getInstance("SHA256withRSA");
        signer.initSign(priv);
        signer.update(tbs);

        byte[] cert = seq(tbs, signAlg, bitString(signer.sign()));
        return CertificateFactory.getInstance("X.509")
                .generateCertificate(new java.io.ByteArrayInputStream(cert));
    }

    // SubjectPublicKeyInfo 里的 RSAPublicKey ::= SEQUENCE { modulus, publicExponent }
    private static byte[] encodeRsaPublicKey(RSAPublicKey pub) {
        return seq(integer(pub.getModulus()), integer(pub.getPublicExponent()));
    }

    // ---------------------------------------------------------------- DER 编码

    private static byte[] seq(byte[]... parts) {
        return tlv(0x30, concat(parts));
    }

    private static byte[] setOf(byte[]... parts) {
        return tlv(0x31, concat(parts));
    }

    private static byte[] integer(BigInteger v) {
        return tlv(0x02, v.toByteArray());
    }

    private static byte[] bitString(byte[] payload) {
        byte[] body = new byte[payload.length + 1]; // 首字节 0 = 无未使用位
        System.arraycopy(payload, 0, body, 1, payload.length);
        return tlv(0x03, body);
    }

    private static byte[] oid(String dotted) {
        String[] p = dotted.split("\\.");
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        bos.write(Integer.parseInt(p[0]) * 40 + Integer.parseInt(p[1]));
        for (int i = 2; i < p.length; i++) {
            long v = Long.parseLong(p[i]);
            int shift = 0;
            for (long x = v; x > 0x7F; x >>= 7) shift += 7;
            for (; shift > 0; shift -= 7) {
                bos.write(0x80 | (int) ((v >> shift) & 0x7F));
            }
            bos.write((int) (v & 0x7F));
        }
        return tlv(0x06, bos.toByteArray());
    }

    private static byte[] utf8(String s) {
        return tlv(0x0C, s.getBytes(StandardCharsets.UTF_8));
    }

    // UTCTime: YYMMDDHHMMSSZ
    private static byte[] utc(Calendar c) {
        StringBuilder sb = new StringBuilder();        two(sb, c.get(Calendar.YEAR) % 100);
        two(sb, c.get(Calendar.MONTH) + 1);
        two(sb, c.get(Calendar.DAY_OF_MONTH));
        two(sb, c.get(Calendar.HOUR_OF_DAY));
        two(sb, c.get(Calendar.MINUTE));
        two(sb, c.get(Calendar.SECOND));
        sb.append('Z');
        return tlv(0x17, sb.toString().getBytes(StandardCharsets.US_ASCII));
    }

    private static void two(StringBuilder sb, int v) {
        if (v < 10) sb.append('0');
        sb.append(v);
    }

    private static byte[] tlv(int tag, byte[] body) {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        bos.write(tag);
        if (body.length < 0x80) {
            bos.write(body.length);
        } else {
            int len = body.length;
            int n = (32 - Integer.numberOfLeadingZeros(len) + 7) / 8;
            bos.write(0x80 | n);
            for (int i = n - 1; i >= 0; i--) {
                bos.write((len >> (8 * i)) & 0xFF);
            }
        }
        bos.write(body, 0, body.length);
        return bos.toByteArray();
    }

    private static byte[] nul() {
        return new byte[]{0x05, 0x00};
    }

    private static byte[] concat(byte[]... parts) {
        int n = 0;
        for (byte[] p : parts) n += p.length;
        byte[] out = new byte[n];
        int off = 0;
        for (byte[] p : parts) {
            System.arraycopy(p, 0, out, off, p.length);
            off += p.length;
        }
        return out;
    }
}
