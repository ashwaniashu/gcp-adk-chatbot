import os
from google.adk.agents import Agent

root_agent = Agent(
    name="chat_agent",
    model=os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite"),
    description="A simple general-purpose AI assistant.",
    instruction="Answer questions clearly and accurately. If unsure, say so."
)
