from direct.directnotify.DirectNotifyGlobal import directNotify
from direct.task import Task
from otp.distributed.OtpDoGlobals import *
from otp.distributed.DistributedDistrictAI import DistributedDistrictAI
from toontown.distributed import ToontownDistrictStatsAI

from direct.distributed.PyDatagram import PyDatagram
from otp.ai.AIMsgTypes import STATESERVER_OBJECT_DELETE_RAM

class ToontownDistrictAI(DistributedDistrictAI):
    """
    See Also: "toontown/src/distributed/DistributedDistrict.py"
    """
    notify = directNotify.newCategory("ToontownDistrictAI")

    def __init__(self, air, name="untitled"):
        DistributedDistrictAI.__init__(self, air, name)
        self.stats = None
        self.ahnnLog = False

    def generate(self):
        DistributedDistrictAI.generate(self)
        self.stats = ToontownDistrictStatsAI.ToontownDistrictStatsAI(self.air)
        self.stats.toontownDistrictId = self.doId
        self.stats.generateOtpObject(self.stats.defaultParent, self.stats.defaultZone)

        # Add the delete message for the stats object as a post remove.
        datagram = PyDatagram()
        datagram.addServerHeader(
            self.stats.doId, self.air.ourChannel, STATESERVER_OBJECT_DELETE_RAM)
        # The Id of the object in question
        datagram.addUint32(self.stats.doId)
        self.air.addPostSocketClose(datagram)

    def delete(self):
        DistributedDistrictAI.delete(self)
        if(self.stats is not None):
            self.stats.requestDelete()
            self.stats = None

    def allowAHNNLog(self, ahnnLog):
        self.ahnnLog = ahnnLog

    def d_allowAHNNLog(self, ahnnLog):
        self.sendUpdate('allowAHNNLog', [ahnnLog])

    def b_allowAHNNLog(self, ahnnLog):
        self.allowAHNNLog(ahnnLog)
        self.d_allowAHNNLog(ahnnLog)

    def getAllowAHNNLog(self):
        return self.ahnnLog
