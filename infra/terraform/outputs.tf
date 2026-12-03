output "instance_id" {
  value = aws_instance.votespace.id
}

output "public_ip" {
  value = aws_instance.votespace.public_ip
}

output "app_url" {
  value = "http://${aws_instance.votespace.public_ip}:3000"
}
