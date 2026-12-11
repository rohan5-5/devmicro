from fastapi import FastAPI, HTTPException, Depends
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, EmailStr
from typing import List, Optional
import uvicorn
import os
from datetime import datetime
import logging
from sqlalchemy import create_engine, Column, Integer, String, DateTime
from sqlalchemy.ext.declarative import declarative_base
from sqlalchemy.orm import sessionmaker, Session
import redis
import json

# Logging configuration
logging.basicConfig(
    level=logging.INFO,
    format='{"timestamp": "%(asctime)s", "level": "%(levelname)s", "message": "%(message)s", "service": "user-service"}'
)
logger = logging.getLogger(__name__)

# Environment variables
DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://dbadmin:password@localhost:5432/usersdb")
REDIS_HOST = os.getenv("REDIS_HOST", "localhost")
REDIS_PORT = int(os.getenv("REDIS_PORT", 6379))
REDIS_PASSWORD = os.getenv("REDIS_PASSWORD", "")
SERVICE_PORT = int(os.getenv("SERVICE_PORT", 8000))

# Database setup
engine = create_engine(DATABASE_URL)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
Base = declarative_base()

# Redis setup
redis_client = redis.Redis(
    host=REDIS_HOST,
    port=REDIS_PORT,
    password=REDIS_PASSWORD,
    decode_responses=True,
    ssl=True if REDIS_PASSWORD else False
)

# Database Models
class UserDB(Base):
    __tablename__ = "users"
    
    id = Column(Integer, primary_key=True, index=True)
    email = Column(String, unique=True, index=True)
    name = Column(String)
    created_at = Column(DateTime, default=datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)

# Create tables
Base.metadata.create_all(bind=engine)

# Pydantic Models
class UserCreate(BaseModel):
    email: EmailStr
    name: str

class UserUpdate(BaseModel):
    name: Optional[str] = None
    email: Optional[EmailStr] = None

class User(BaseModel):
    id: int
    email: str
    name: str
    created_at: datetime
    updated_at: datetime

    class Config:
        from_attributes = True

# FastAPI app
app = FastAPI(
    title="User Service",
    description="Microservice for user management",
    version="1.0.0"
)

# CORS middleware
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Dependency
def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()

# Health check endpoints
@app.get("/health")
async def health_check():
    """Health check endpoint for Kubernetes liveness probe"""
    return {
        "status": "healthy",
        "service": "user-service",
        "timestamp": datetime.utcnow().isoformat()
    }

@app.get("/ready")
async def readiness_check():
    """Readiness check endpoint for Kubernetes readiness probe"""
    try:
        # Check database connection
        db = SessionLocal()
        db.execute("SELECT 1")
        db.close()
        
        # Check Redis connection
        redis_client.ping()
        
        return {
            "status": "ready",
            "service": "user-service",
            "database": "connected",
            "cache": "connected",
            "timestamp": datetime.utcnow().isoformat()
        }
    except Exception as e:
        logger.error(f"Readiness check failed: {str(e)}")
        raise HTTPException(status_code=503, detail="Service not ready")

# CRUD endpoints
@app.post("/users", response_model=User, status_code=201)
async def create_user(user: UserCreate, db: Session = Depends(get_db)):
    """Create a new user"""
    logger.info(f"Creating user with email: {user.email}")
    
    # Check if user already exists
    existing_user = db.query(UserDB).filter(UserDB.email == user.email).first()
    if existing_user:
        logger.warning(f"User with email {user.email} already exists")
        raise HTTPException(status_code=400, detail="User with this email already exists")
    
    # Create new user
    db_user = UserDB(email=user.email, name=user.name)
    db.add(db_user)
    db.commit()
    db.refresh(db_user)
    
    # Invalidate cache
    redis_client.delete("users:all")
    
    logger.info(f"User created successfully with ID: {db_user.id}")
    return db_user

@app.get("/users", response_model=List[User])
async def get_users(skip: int = 0, limit: int = 100, db: Session = Depends(get_db)):
    """Get list of users with pagination"""
    logger.info(f"Fetching users with skip={skip}, limit={limit}")
    
    # Try to get from cache
    cache_key = f"users:all:{skip}:{limit}"
    cached_users = redis_client.get(cache_key)
    
    if cached_users:
        logger.info("Returning users from cache")
        return json.loads(cached_users)
    
    # Get from database
    users = db.query(UserDB).offset(skip).limit(limit).all()
    users_dict = [User.from_orm(user).dict() for user in users]
    
    # Cache for 5 minutes
    redis_client.setex(cache_key, 300, json.dumps(users_dict, default=str))
    
    logger.info(f"Returning {len(users)} users from database")
    return users

@app.get("/users/{user_id}", response_model=User)
async def get_user(user_id: int, db: Session = Depends(get_db)):
    """Get a specific user by ID"""
    logger.info(f"Fetching user with ID: {user_id}")
    
    # Try to get from cache
    cache_key = f"users:{user_id}"
    cached_user = redis_client.get(cache_key)
    
    if cached_user:
        logger.info(f"Returning user {user_id} from cache")
        return json.loads(cached_user)
    
    # Get from database
    user = db.query(UserDB).filter(UserDB.id == user_id).first()
    if not user:
        logger.warning(f"User with ID {user_id} not found")
        raise HTTPException(status_code=404, detail="User not found")
    
    user_dict = User.from_orm(user).dict()
    
    # Cache for 5 minutes
    redis_client.setex(cache_key, 300, json.dumps(user_dict, default=str))
    
    logger.info(f"Returning user {user_id} from database")
    return user

@app.put("/users/{user_id}", response_model=User)
async def update_user(user_id: int, user_update: UserUpdate, db: Session = Depends(get_db)):
    """Update a user"""
    logger.info(f"Updating user with ID: {user_id}")
    
    db_user = db.query(UserDB).filter(UserDB.id == user_id).first()
    if not db_user:
        logger.warning(f"User with ID {user_id} not found")
        raise HTTPException(status_code=404, detail="User not found")
    
    # Update fields
    if user_update.name is not None:
        db_user.name = user_update.name
    if user_update.email is not None:
        db_user.email = user_update.email
    
    db_user.updated_at = datetime.utcnow()
    
    db.commit()
    db.refresh(db_user)
    
    # Invalidate cache
    redis_client.delete(f"users:{user_id}")
    redis_client.delete("users:all")
    
    logger.info(f"User {user_id} updated successfully")
    return db_user

@app.delete("/users/{user_id}", status_code=204)
async def delete_user(user_id: int, db: Session = Depends(get_db)):
    """Delete a user"""
    logger.info(f"Deleting user with ID: {user_id}")
    
    db_user = db.query(UserDB).filter(UserDB.id == user_id).first()
    if not db_user:
        logger.warning(f"User with ID {user_id} not found")
        raise HTTPException(status_code=404, detail="User not found")
    
    db.delete(db_user)
    db.commit()
    
    # Invalidate cache
    redis_client.delete(f"users:{user_id}")
    redis_client.delete("users:all")
    
    logger.info(f"User {user_id} deleted successfully")
    return None

# Metrics endpoint for Prometheus
@app.get("/metrics")
async def metrics():
    """Prometheus metrics endpoint"""
    # In production, use prometheus_client library
    return {
        "service": "user-service",
        "status": "operational"
    }

if __name__ == "__main__":
    logger.info(f"Starting User Service on port {SERVICE_PORT}")
    uvicorn.run(app, host="0.0.0.0", port=SERVICE_PORT)
