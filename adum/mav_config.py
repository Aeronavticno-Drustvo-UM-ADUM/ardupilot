#!/usr/bin/env python3
"""Download and upload ArduPilot parameters over a USB serial (VCP) connection.

    mav_config.py diff [FILE]        save the parameters that differ from the firmware defaults
    mav_config.py diff all [FILE]    save all parameters
    mav_config.py upload [FILE]      show the differences, ask Y/N, upload FILE
    mav_config.py wipe               ask Y/N, erase all parameters (firmware defaults) and reboot
    mav_config.py cli                open MAVProxy (interactive MAVLink command line) on the board

FILE defaults to ./config.param.
The port is detected from the USB manufacturer string "ArduPilot"; use --port to override.
Needs pymavlink, pyserial and MAVProxy (all in the .arduenv venv).
"""

import argparse
import logging
import os
import sys
import time

from pymavlink import mavftp, mavutil
from pymavlink.mavparm import MAVParmDict
from serial.tools import list_ports

DEFAULT_FILE = "config.param"
DEFAULT_BAUD = 115200  # ignored by USB CDC, used for real UARTs
HEARTBEAT_TIMEOUT_S = 10
FTP_TIMEOUT_S = 60
REBOOT_TIMEOUT_S = 30
COMMAND_ACK_TIMEOUT_S = 3
MAX_UPLOAD_PASSES = 4  # later passes pick up parameters that appear once their enabling parameter is set
VOLATILE_PREFIX = "STAT_"  # runtime counters the firmware rewrites itself
PARAM_FILE_PATH = "@PARAM/param.pck?withdefaults=1"  # board-generated file: values plus firmware defaults
FLOAT_FTP_TYPE = 4  # MAVFTP parameter types 1..3 are integers, 4 is float32


def find_ardupilot_port():
    """Return the device path of the single connected ArduPilot USB port, or exit with a message."""
    matches = []
    for port in list_ports.comports():
        manufacturer = (port.manufacturer or "").lower()
        if "ardupilot" in manufacturer:
            matches.append(port.device)

    if not matches:
        sys.exit("No ArduPilot USB device found. Plug in the board or pass --port.")
    if len(matches) > 1:
        sys.exit("Several ArduPilot devices found (%s). Pass --port." % ", ".join(matches))
    return matches[0]


def connect(port, baud):
    """Open the MAVLink connection and wait for the autopilot heartbeat."""
    print("Connecting to %s ..." % port)
    link = mavutil.mavlink_connection(port, baud=baud)
    heartbeat = link.wait_heartbeat(timeout=HEARTBEAT_TIMEOUT_S)
    if heartbeat is None:
        sys.exit("No heartbeat from %s within %d s." % (port, HEARTBEAT_TIMEOUT_S))
    print("Connected to system %d, component %d" % (link.target_system, link.target_component))
    return link


class IgnoreFtpSizeWarning(logging.Filter):
    """Drop pymavlink's 'expected N, got M' warning: the board announces an upper bound for the file size."""

    def filter(self, record):
        return not record.getMessage().startswith("expected ")


def fetch_params(link):
    """Download the board's parameter file over MAVFTP. Returns (values, defaults) as {name: (number, ftp_type)}.

    'defaults' holds the firmware default of every parameter (equal to the value when not changed).
    """
    decoded = []

    def decode_file(file_handle):
        """MAVFTP callback: decode the downloaded parameter file."""
        data = file_handle.read()
        decoded.append(mavftp.MAVFTP.ftp_param_decode(data))
        return mavftp.MAVFTPReturn("GetParams", mavftp.FtpError.Success)

    ftp = mavftp.MAVFTP(link, link.target_system, link.target_component)
    ftp.cmd_get([PARAM_FILE_PATH], callback=decode_file)
    result = ftp.process_ftp_reply("getparams", timeout=FTP_TIMEOUT_S)
    if result.error_code != mavftp.FtpError.Success or not decoded or decoded[0] is None:
        sys.exit("MAVFTP parameter download failed.")

    values = mavftp.MAVFTP.extract_params(decoded[0].params, "none")
    defaults = mavftp.MAVFTP.extract_params(decoded[0].defaults, "none")
    return values, defaults


def format_value(value, ftp_type):
    """Text form of a parameter value: integer types without decimals, floats with float32 precision."""
    if ftp_type == FLOAT_FTP_TYPE:
        return "%.8g" % value
    return "%d" % int(value)


def write_param_file(path, params):
    """Write {name: (number, ftp_type)} as sorted 'NAME,value' lines, without the volatile counters."""
    with open(path, "w") as param_file:
        for name in sorted(params):
            if name.startswith(VOLATILE_PREFIX):
                continue
            value, ftp_type = params[name]
            param_file.write("%s,%s\n" % (name, format_value(value, ftp_type)))


def values_differ(first, second, ftp_type):
    """True if two values differ at the precision the board stores."""
    if ftp_type == FLOAT_FTP_TYPE:
        return abs(first - second) > 1e-6 * max(1.0, abs(second))
    return int(first) != int(second)


def command_diff(args):
    """Save the non-default parameters, or all of them with 'all', to a file."""
    words = list(args.words)
    save_all = bool(words) and words[0] == "all"
    if save_all:
        words.pop(0)
    if len(words) > 1:
        sys.exit("Usage: diff [all] [FILE]")
    file_path = words[0] if words else DEFAULT_FILE

    link = connect(args.port or find_ardupilot_port(), args.baud)
    values, defaults = fetch_params(link)

    if save_all:
        selected = values
    else:
        selected = {}
        for name, (value, ftp_type) in values.items():
            if name not in defaults or values_differ(value, defaults[name][0], ftp_type):
                selected[name] = (value, ftp_type)

    write_param_file(file_path, selected)
    label = "parameters" if save_all else "non-default parameters"
    print("Saved %d %s to %s" % (len(selected), label, file_path))


def read_wanted_params(path):
    """Parse a .param file with pymavlink's reader. Returns {name: number} without the volatile counters."""
    parsed = MAVParmDict()
    if not parsed.load(path):
        sys.exit("Could not read %s." % path)
    return {name: value for name, value in parsed.items() if not name.startswith(VOLATILE_PREFIX)}


def find_changes(wanted, values):
    """Compare file and board. Returns (changes, unknown); a change is (name, board value, file value, ftp_type)."""
    unknown = sorted(name for name in wanted if name not in values)
    changes = []
    for name in sorted(wanted):
        if name not in values:
            continue
        board_value, ftp_type = values[name]
        if values_differ(wanted[name], board_value, ftp_type):
            changes.append((name, board_value, wanted[name], ftp_type))
    return changes, unknown


def print_changes(changes, unknown, wanted):
    """List what an upload would do."""
    for name in unknown:
        print("  skip (not on board): %s" % name)
    for name, board_value, file_value, ftp_type in changes:
        print("  %-18s %s -> %s" % (name, format_value(board_value, ftp_type), format_value(file_value, ftp_type)))
    unchanged = len(wanted) - len(changes) - len(unknown)
    print("%d to change, %d unchanged, %d unknown" % (len(changes), unchanged, len(unknown)))


def command_upload(args):
    """Compare the file with the board, ask for confirmation, then upload the differing parameters."""
    wanted = read_wanted_params(args.file)
    link = connect(args.port or find_ardupilot_port(), args.baud)
    setter = MAVParmDict()
    attempted = set()
    failed = []
    unknown = []

    for pass_number in range(MAX_UPLOAD_PASSES):
        values, _defaults = fetch_params(link)
        changes, unknown = find_changes(wanted, values)

        # A parameter already sent that still differs: the board refused it or rewrote it
        failed = [name for name, _old, _new, _type in changes if name in attempted]
        changes = [change for change in changes if change[0] not in attempted]

        if pass_number == 0:
            print_changes(changes, unknown, wanted)
            if not changes:
                print("Nothing to upload.")
                return
            if not args.yes:
                answer = input("Upload %d parameters from %s to the board? [y/N] " % (len(changes), args.file))
                if answer.strip().lower() != "y":
                    print("Aborted.")
                    return

        if not changes:
            break
        if pass_number > 0:
            print("Applying %d parameters that appeared after the previous pass" % len(changes))

        for name, _old_value, new_value, _ftp_type in changes:
            attempted.add(name)
            setter.mavset(link, name, new_value)

    for name in unknown:
        print("  still not on board: %s" % name)
    for name in failed:
        print("  FAILED: %s (board kept or changed the value)" % name)
    print("Uploaded %d, failed %d." % (len(attempted) - len(failed), len(failed)))
    if failed:
        sys.exit(1)
    print("Some parameters only take effect after a reboot.")


def send_command(link, command, param1):
    """Send a COMMAND_LONG with one parameter and return True if the board accepted it."""
    link.mav.command_long_send(link.target_system, link.target_component, command, 0,
                               param1, 0, 0, 0, 0, 0, 0)
    ack = link.recv_match(type="COMMAND_ACK", blocking=True, timeout=COMMAND_ACK_TIMEOUT_S)
    return ack is not None and ack.result == mavutil.mavlink.MAV_RESULT_ACCEPTED


def wait_for_board(baud):
    """Wait for the board to show up again after a reboot (its port name may change) and connect to it."""
    print("Waiting for the board to restart ...")
    time.sleep(3)  # let the old USB device disappear first
    deadline = time.time() + REBOOT_TIMEOUT_S
    while time.time() < deadline:
        try:
            return connect(find_ardupilot_port(), baud)
        except (SystemExit, OSError):
            time.sleep(1)
    sys.exit("Board did not come back within %d s." % REBOOT_TIMEOUT_S)


def command_wipe(args):
    """Ask for confirmation, erase all stored parameters (firmware defaults after reboot) and reboot the board."""
    link = connect(args.port or find_ardupilot_port(), args.baud)
    if not args.yes:
        answer = input("ERASE all parameters on the board and reboot? [y/N] ")
        if answer.strip().lower() != "y":
            print("Aborted. Board unchanged.")
            return

    erase_all = 2  # MAV_CMD_PREFLIGHT_STORAGE param1: reset all parameters to firmware defaults
    reboot_autopilot = 1  # MAV_CMD_PREFLIGHT_REBOOT_SHUTDOWN param1: reboot the autopilot
    if not send_command(link, mavutil.mavlink.MAV_CMD_PREFLIGHT_STORAGE, erase_all):
        sys.exit("Board refused the parameter erase.")
    send_command(link, mavutil.mavlink.MAV_CMD_PREFLIGHT_REBOOT_SHUTDOWN, reboot_autopilot)  # may reboot before it acks
    link.close()

    wait_for_board(args.baud).close()
    print("Board wiped and restarted with the firmware defaults.")


def stable_port_path(device):
    """Return the /dev/serial/by-id path of a port: it keeps its name when the board re-enumerates (ttyACM0 -> ttyACM1)."""
    by_id_dir = "/dev/serial/by-id"
    if os.path.isdir(by_id_dir):
        for name in sorted(os.listdir(by_id_dir)):
            link_path = os.path.join(by_id_dir, name)
            if os.path.realpath(link_path) == os.path.realpath(device):
                return link_path
    return device


def command_cli(args):
    """Replace this process with MAVProxy connected to the board."""
    mavproxy_path = os.path.join(os.path.dirname(sys.executable), "mavproxy.py")
    if not os.path.exists(mavproxy_path):
        sys.exit("MAVProxy not found. Install it: %s -m pip install MAVProxy" % sys.executable)
    port = args.port or stable_port_path(find_ardupilot_port())
    os.execv(sys.executable, [sys.executable, mavproxy_path, "--master=%s" % port, "--baudrate=%d" % args.baud,
                           "--streamrate=-1"])  # do not request streams: ArduPilot stores them as MAVn_* parameters


def parse_arguments():
    """Build the command line interface."""
    parser = argparse.ArgumentParser(description="Download/upload ArduPilot parameters over USB.")
    parser.add_argument("--port", help="serial port (default: auto-detect the ArduPilot USB device)")
    parser.add_argument("--baud", type=int, default=DEFAULT_BAUD, help="baud rate for real UARTs")
    subcommands = parser.add_subparsers(dest="command", required=True)

    diff = subcommands.add_parser("diff", help="save non-default parameters ('diff all': all parameters)")
    diff.add_argument("words", nargs="*", metavar="[all] [FILE]")
    diff.set_defaults(handler=command_diff)

    upload = subcommands.add_parser("upload", help="upload parameters from a file")
    upload.add_argument("file", nargs="?", default=DEFAULT_FILE)
    upload.add_argument("-y", "--yes", action="store_true", help="skip the Y/N confirmation")
    upload.set_defaults(handler=command_upload)

    wipe = subcommands.add_parser("wipe", help="erase all parameters and reboot")
    wipe.add_argument("-y", "--yes", action="store_true", help="skip the Y/N confirmation")
    wipe.set_defaults(handler=command_wipe)

    cli = subcommands.add_parser("cli", help="open MAVProxy on the board")
    cli.set_defaults(handler=command_cli)

    return parser.parse_args()


def main():
    logging.getLogger().addFilter(IgnoreFtpSizeWarning())
    args = parse_arguments()
    args.handler(args)


if __name__ == "__main__":
    main()
