output "public_ip" {
  description = "Elastic IP address of the SonarQube instance."
  value       = aws_eip.sonarqube.public_ip
}

output "sonarqube_url" {
  description = "SonarQube web UI base URL."
  value       = "http://${aws_eip.sonarqube.public_ip}:9000"
}

output "instance_id" {
  description = "EC2 instance ID."
  value       = aws_instance.sonarqube.id
}

output "data_volume_id" {
  description = "EBS data volume ID. Used by Makefile snapshot target."
  value       = aws_ebs_volume.data.id
}

output "availability_zone" {
  description = "AZ of the EC2 instance."
  value       = aws_instance.sonarqube.availability_zone
}
