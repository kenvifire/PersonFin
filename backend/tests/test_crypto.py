from app.crypto import encrypt_token, decrypt_token


def test_round_trips_a_token():
    ciphertext = encrypt_token("https://user:pass@bridge.simplefin.org/simplefin")
    assert ciphertext != "https://user:pass@bridge.simplefin.org/simplefin"
    assert decrypt_token(ciphertext) == "https://user:pass@bridge.simplefin.org/simplefin"
