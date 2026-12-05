import os
import sys
import signal
import subprocess

from . import installer, utils
from .app import App
from .config import Config


def main():
	signal.signal(signal.SIGINT, signal.SIG_IGN)
	if os.geteuid() != 0:
		sys.exit("Must be run as root")
	problems = utils.autodetect_problems() + utils.desktop_problems()
	if problems:
		sys.exit("\n".join(problems))
	fake_mode = "--test" in sys.argv[1:]
	missing = utils.missing_tools()
	if missing and not fake_mode:
		sys.exit("This installer image is incomplete. Download it again.\n"
		         f"Missing tools: {', '.join(missing)}")
	config = Config(boot_mode=utils.detect_boot_mode(), fake_mode=fake_mode,
	                secure_boot=utils.secure_boot_enabled())
	app = App(config)
	if app.run() and not config.fake_mode:
		installer.run_install(config)
	elif app.shutdown_requested:
		subprocess.run(["systemctl", "poweroff"])


if __name__ == "__main__":
	main()
