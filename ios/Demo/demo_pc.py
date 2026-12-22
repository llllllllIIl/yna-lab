#!/usr/bin/env python3
"""A pretend YNA Lab PC for the simulator: it speaks the language of docs/api.md with made-up data.

    demo_pc.py [port]

It pairs with the code 123456, or directly with the token "demo". What it shows is a scenario, chosen while it runs:

    curl localhost:8765/demo                                       the scenarios
    curl localhost:8765/demo -d '{"scenario":"working"}'           starts one, from the beginning
    curl localhost:8765/demo/input                                 what the phone did on the remote screen
    curl localhost:8765/demo/call                                  what the phone sent during the calls
    curl -X POST localhost:8765/demo/call/drop                     every connection falls

Every area of the contract is a file in pc/, with its own data and scenarios; state.py says how to add one.
"""
import asyncio
import sys

from pc import call, chats, events, media, screen, state, system, video, voices  # noqa: F401 (each one adds its routes)


async def main(port):
    state.reset("normal")
    await state.app.serve(port)


if __name__ == "__main__":
    try:
        asyncio.run(main(int(sys.argv[1]) if len(sys.argv) > 1 else 8765))
    except KeyboardInterrupt:
        pass
