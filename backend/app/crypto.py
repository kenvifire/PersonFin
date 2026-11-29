from cryptography.fernet import Fernet

from app.config import get_settings


def encrypt_token(plaintext: str) -> str:
    return Fernet(get_settings().encryption_key.encode()).encrypt(plaintext.encode()).decode()


def decrypt_token(ciphertext: str) -> str:
    return Fernet(get_settings().encryption_key.encode()).decrypt(ciphertext.encode()).decode()
