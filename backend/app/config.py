from functools import lru_cache

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Typed view of environment variables.
    Names are matched case-insensitively"""

    model_config = SettingsConfigDict(env_file=".env",env_file_encoding="utf-8",extra="ignore")

    app_env:str = "development"
    database_url: str
    frontend_origin:str = "http://localhost:3000"
    rule_confidence_threshold:float = Field(default=0.6, ge=0.0, le=1.0)

@lru_cache
def get_settings() -> Settings:
    return Settings()

