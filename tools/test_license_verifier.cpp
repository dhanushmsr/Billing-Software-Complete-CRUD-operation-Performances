#include <cassert>
#include <cstdio>
#include <cstdint>
#include <string>
#include <vector>
#include <iostream>
#include "../windows_license_verifier.hpp"

static std::vector<uint8_t> hex_to_bytes(const std::string& hex) {
    std::vector<uint8_t> out;
    for (size_t i = 0; i + 1 < hex.size(); i += 2) {
        unsigned int b = 0;
        std::sscanf(hex.c_str() + i, "%02x", &b);
        out.push_back(static_cast<uint8_t>(b));
    }
    return out;
}

int main(int argc, char** argv) {
    // 1. Official RFC 8032 Section 7.1 TEST 1 (empty message)
    {
        auto pk = hex_to_bytes("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a");
        auto sig = hex_to_bytes(
            "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
            "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b");
        assert(ub_license::ed25519_verify(sig.data(), nullptr, 0, pk.data()));
        // Flip one bit in signature -> must reject
        auto bad_sig = sig;
        bad_sig[0] ^= 0x01;
        assert(!ub_license::ed25519_verify(bad_sig.data(), nullptr, 0, pk.data()));
    }

    // 2. Official RFC 8032 Section 7.1 TEST 2 (1-byte message 0x72)
    {
        auto pk = hex_to_bytes("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c");
        auto msg = hex_to_bytes("72");
        auto sig = hex_to_bytes(
            "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da"
            "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00");
        assert(ub_license::ed25519_verify(sig.data(), msg.data(), msg.size(), pk.data()));
        auto bad_msg = msg;
        bad_msg[0] = 0x73;
        assert(!ub_license::ed25519_verify(sig.data(), bad_msg.data(), bad_msg.size(), pk.data()));
    }

    // 3. Official RFC 8032 Section 7.1 TEST 3 (2-byte message 0xaf82)
    {
        auto pk = hex_to_bytes("fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025");
        auto msg = hex_to_bytes("af82");
        auto sig = hex_to_bytes(
            "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac"
            "18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a");
        assert(ub_license::ed25519_verify(sig.data(), msg.data(), msg.size(), pk.data()));
    }

    // 4. Optional CLI mode to verify a live Python-generated SBL2 token:
    //    test_license_verifier <token> <machine_id> <key_id> <pub_b64> <now_unix> <expect_ok:0|1>
    if (argc == 7) {
        std::string token = argv[1];
        std::string mch = argv[2];
        std::string kid = argv[3];
        std::string pub = argv[4];
        int64_t now = std::stoll(argv[5]);
        bool expect_ok = std::string(argv[6]) == "1";
        bool got = ub_license::verify_sbl2_token(token, mch, kid, pub, now);
        if (got != expect_ok) {
            std::cerr << "FAIL: expected " << expect_ok << " got " << got << "\n";
            return 1;
        }
        return 0;
    }

    // 5. Fail closed when key is empty
    assert(!ub_license::verify_sbl2_token("SBL2.e30.e30", "MCH-1111-2222-3333", "", "", 1700000000));
    std::cout << "RFC 8032 Ed25519 & SBL2 fail-closed checks PASSED\n";
    return 0;
}
