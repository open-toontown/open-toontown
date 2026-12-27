### Note: This is the "legacy" branch.  This branch preserves the original server communication as it was from the 2013 client (sv1.0.47.38).  Any drastic server-sided changes (mainly the .dc files) are forbidden, although client only changes are permitted.  It is also not recommended to use for new projects for security reasons, you should be using the "develop" branch instead.

# Open Toontown
This repository contains the code for Open Toontown, based on the latest version of Disney's Toontown Online (sv1.0.47.38).

# Setup
After cloning the repository, you will need to clone the [resources](https://github.com/open-toontown/resources) repository inside the directory where you cloned the source repo.

Secondly, you will need to install this project's dependencies, which uses a specific version of Panda3D, which includes `libotp` and `libtoontown`.  Providing Panda3D SDK installers have been deprecated in favor of Python wheels.   Make sure that the latest version of [Python](https://www.python.org/downloads/) is installed, and then install the dependencies using pip:
```shell
$ pip install -r requirements.txt
```

(NOTE: Only Panda3D wheels for 64-bit (amd64) Windows and Apple Silicon (arm64) macOS (very untested) are provided as of writing, wheels for macOS and Linux are planned.  Until then, you will have to build Panda3D yourself, head on over to [our Panda3D fork](https://github.com/open-toontown/panda3d) and read the "Building Panda3D" section on the README file there.)

# Starting the Server and Game
To start the server and run the game locally, go to your platform directory (`win32` for Windows, `darwin` for Mac and `linux` for Linux), and make sure you start the following scripts in order:

`OTP Server -> UberDOG (UD) Server -> AI (District) Server -> Game Client`

Be sure to wait till the servers have finished booting before starting the next.  If done correctly, you should be able to make your toon and play the game!

# Contributing
Submitting issues and Pull Requests are encouraged and welcome.

How you commit changes is your choice, but please include what you did and a basic description so that we know exactly what was modified. Here are some examples:

* `minigames: Fix crash when entering the trolley`
* `racing: Fix possible race condition when two racers tied`
* `golf: Refix wonky physics once and for all (hopefully)`
