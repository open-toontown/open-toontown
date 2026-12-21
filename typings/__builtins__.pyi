from direct.showbase.ShowBaseGlobal import vfs
from toontown.toonbase.ToonBase import ToonBase
from otp.ai.AIBase import AIBase
from toontown.launcher.QuickStartLauncher import QuickStartLauncher

base: ToonBase

from toontown.toonbase.ToontownLoader import ToontownLoader
loader: ToontownLoader

from panda3d.core import VirtualFileSystem, Notify, ClockObject, PandaSystem
from panda3d.core import ConfigPageManager, ConfigVariableManager
from panda3d.core import NodePath, PGTop
__dev__: bool
vfs: VirtualFileSystem
ostream: Notify
globalClock: ClockObject
cpMgr: ConfigPageManager
cvMgr: ConfigVariableManager
pandaSystem: PandaSystem

render: NodePath
render2d: NodePath
aspect2d: NodePath
hidden: NodePath
camera: NodePath

from direct.task.Task import TaskManager
taskMgr: TaskManager

from direct.showbase.Messenger import Messenger
messenger: Messenger

launcher: QuickStartLauncher
simbase: AIBase

from toontown.toon.LocalToon import LocalToon
localAvatar: LocalToon
