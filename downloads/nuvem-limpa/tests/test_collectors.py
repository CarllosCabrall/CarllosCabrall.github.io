"""Coletores com clientes falsos (rodam sem boto3/moto, em qualquer máquina).

Se moto+boto3 estiverem instalados, um teste extra de integração roda;
sem eles, é pulado e declarado como pulado.
"""
import unittest

from nuvemlimpa.collectors.aws import coletar_ec2, coletar_iam, coletar_rds, coletar_s3
from nuvemlimpa.models import Snapshot


class ErroAWS(Exception):
    def __init__(self, codigo="AccessDenied"):
        self.response = {"Error": {"Code": codigo}}


class Ec2Falso:
    def describe_instances(self):
        return {"Reservations": [{"Instances": [{
            "InstanceId": "i-abc", "InstanceType": "t3.micro",
            "State": {"Name": "running"}, "LaunchTime": None,
            "BlockDeviceMappings": [{"Ebs": {"VolumeId": "vol-abc"}}],
            "SecurityGroups": [{"GroupId": "sg-abc"}],
            "MetadataOptions": {"HttpTokens": "required"},
            "Tags": [{"Key": "Name", "Value": "srv-falso"}]}]}]}

    def describe_volumes(self):
        return {"Volumes": [{"VolumeId": "vol-abc", "State": "in-use", "VolumeType": "gp3",
                             "Size": 20, "Encrypted": True, "Tags": []}]}

    def describe_snapshots(self, OwnerIds):
        assert OwnerIds == ["self"]
        return {"Snapshots": []}

    def describe_addresses(self):
        return {"Addresses": [{"AllocationId": "eip-1", "PublicIp": "1.2.3.4"}]}

    def describe_security_groups(self):
        return {"SecurityGroups": [{"GroupId": "sg-abc", "GroupName": "web",
                                    "IpPermissions": [{"IpProtocol": "tcp", "FromPort": 443,
                                                       "ToPort": 443,
                                                       "IpRanges": [{"CidrIp": "0.0.0.0/0"}]}],
                                    "Tags": []}]}


class TestColetores(unittest.TestCase):
    def test_ec2_normaliza(self):
        snap = Snapshot()
        coletar_ec2(Ec2Falso(), "sa-east-1", snap)
        self.assertEqual(snap.erros, [])
        inst = snap.lista("ec2_instances")[0]
        self.assertEqual(inst["nome"], "srv-falso")
        self.assertTrue(inst["imdsv2_obrigatorio"])
        self.assertFalse(snap.lista("eips")[0]["associado"])

    def test_falha_parcial_nao_derruba_scan(self):
        class Ec2Negado(Ec2Falso):
            def describe_volumes(self):
                raise ErroAWS()

        snap = Snapshot()
        coletar_ec2(Ec2Negado(), "sa-east-1", snap)
        self.assertTrue(snap.parcial)
        self.assertIn("AccessDenied", snap.erros[0]["erro"])
        self.assertEqual(len(snap.lista("ec2_instances")), 1)  # resto coletou

    def test_rds_s3_iam_normalizam(self):
        class RdsFalso:
            def describe_db_instances(self):
                return {"DBInstances": [{"DBInstanceIdentifier": "db-1",
                                         "DBInstanceStatus": "available", "Engine": "postgres",
                                         "AllocatedStorage": 20, "StorageEncrypted": True,
                                         "PubliclyAccessible": False,
                                         "BackupRetentionPeriod": 7,
                                         "DeletionProtection": True, "MultiAZ": True,
                                         "TagList": []}]}

            def describe_db_snapshots(self, SnapshotType):
                return {"DBSnapshots": []}

        class S3Falso:
            def list_buckets(self):
                return {"Buckets": [{"Name": "bucket-falso"}]}

            def get_bucket_location(self, Bucket):
                return {"LocationConstraint": "sa-east-1"}

            def get_bucket_encryption(self, Bucket):
                raise ErroAWS("ServerSideEncryptionConfigurationNotFoundError")

            def get_bucket_versioning(self, Bucket):
                return {"Status": "Enabled"}

            def get_bucket_lifecycle_configuration(self, Bucket):
                raise ErroAWS("NoSuchLifecycleConfiguration")

            def get_bucket_policy_status(self, Bucket):
                return {"PolicyStatus": {"IsPublic": False}}

            def get_bucket_acl(self, Bucket):
                return {"Grants": []}

            def get_public_access_block(self, Bucket):
                return {"PublicAccessBlockConfiguration": {
                    "BlockPublicAcls": True, "IgnorePublicAcls": True,
                    "BlockPublicPolicy": True, "RestrictPublicBuckets": True}}

            def get_bucket_tagging(self, Bucket):
                raise ErroAWS("NoSuchTagSet")

        class IamFalso:
            def list_users(self):
                return {"Users": [{"UserName": "ana"}]}

            def get_login_profile(self, UserName):
                raise ErroAWS("NoSuchEntity")  # sem console: não é erro do scan

            def list_mfa_devices(self, UserName):
                return {"MFADevices": []}

            def list_access_keys(self, UserName):
                return {"AccessKeyMetadata": []}

        snap = Snapshot()
        coletar_rds(RdsFalso(), "sa-east-1", snap)
        coletar_s3(S3Falso(), snap)
        coletar_iam(IamFalso(), snap)
        self.assertEqual(snap.erros, [])
        self.assertIsNone(snap.lista("s3_buckets")[0]["criptografia_padrao"])
        self.assertTrue(snap.lista("s3_buckets")[0]["bloqueio_publico_completo"])
        self.assertFalse(snap.lista("iam_users")[0]["tem_console"])


try:
    import boto3  # noqa: F401
    from moto import mock_aws  # noqa: F401
    TEM_MOTO = True
except ImportError:
    TEM_MOTO = False


@unittest.skipUnless(TEM_MOTO, "moto/boto3 não instalados neste ambiente")
class TestColetoresMoto(unittest.TestCase):
    def test_ec2_com_moto(self):
        import boto3
        from moto import mock_aws

        from nuvemlimpa.collectors.aws import coletar_aws

        with mock_aws():
            ec2 = boto3.client("ec2", region_name="sa-east-1")
            ec2.run_instances(ImageId="ami-12345", MinCount=1, MaxCount=1)
            snap = coletar_aws(None, ["sa-east-1"], False)
            self.assertEqual(len(snap.lista("ec2_instances")), 1)


if __name__ == "__main__":
    unittest.main()
